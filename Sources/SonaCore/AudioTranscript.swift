import Foundation

public enum AudioEvent: Decodable, Sendable {
    case created, partial(AudioSegment), done(String), failure, ignored

    private enum Key: String, CodingKey { case type, text }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .type) {
        case "transcript.created": self = .created
        case "transcript.partial": self = .partial(try AudioSegment(from: decoder))
        case "transcript.done": self = .done(try values.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "error", "transcript.error": self = .failure
        default: self = .ignored
        }
    }
}

private struct AudioWord: Decodable, Sendable {
    let text: String
    let start: TimeInterval?
    let end: TimeInterval?
    let speaker: String?

    private enum Key: String, CodingKey { case text, start, end, speaker }

    init(_ token: (String, TimeInterval, TimeInterval)) {
        (text, start, end, speaker) = (token.0, token.1, token.2, nil)
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        text = try values.decode(String.self, forKey: .text)
        start = try values.decodeIfPresent(Double.self, forKey: .start)
        end = try values.decodeIfPresent(Double.self, forKey: .end)
        if let id = try? values.decode(Int.self, forKey: .speaker) {
            speaker = String(id)
        } else {
            speaker = try? values.decode(String.self, forKey: .speaker)
        }
    }
}

public struct AudioSegment: Decodable, Sendable {
    fileprivate var text: String?
    fileprivate var start: TimeInterval?
    fileprivate var duration: TimeInterval?
    fileprivate var words: [AudioWord]?
    fileprivate var isFinal: Bool?
    fileprivate var speechFinal: Bool?

    private enum CodingKeys: String, CodingKey {
        case text, start, duration, words
        case isFinal = "is_final", speechFinal = "speech_final"
    }

    public init(_ text: String, start: TimeInterval, final: Bool,
                tokens: [(text: String, start: TimeInterval, end: TimeInterval)] = []) {
        self.text = text
        self.start = start
        self.speechFinal = final
        self.words = tokens.map(AudioWord.init)
    }

    fileprivate var value: String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    fileprivate var end: TimeInterval { words?.last?.end ?? (start ?? 0) + (duration ?? 0) }
}

/// One independent recognition timeline per call input. Locked chunks are still
/// provisional at the utterance level: speech_final replaces, never appends to them.
public struct AudioTranscript: Sendable {
    private let source: AudioSource
    private let offset: TimeInterval
    private let trackTurns: Bool
    private var committed = ""
    private var committedTurns: [Turn] = []
    private var lastEnd: TimeInterval = 0
    private var locked: [AudioSegment] = []
    private var interim: AudioSegment?

    public init(source: AudioSource, offset: TimeInterval = 0, trackTurns: Bool = true) {
        self.source = source
        self.offset = offset
        self.trackTurns = trackTurns
    }

    private var pending: [AudioSegment] { locked + (interim.map { [$0] } ?? []) }
    public var text: String {
        ([committed] + pending.map(\.value)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Keep live rendering independent of call length. The complete, merged
    /// speaker timeline is needed only once, when saving.
    public var preview: String {
        let limit = 240
        var tail = String((interim?.value ?? "").suffix(limit))
        for part in locked.reversed() {
            guard tail.count < limit else { break }
            tail = String((part.value.suffix(limit) + (tail.isEmpty ? "" : " " + tail)).suffix(limit))
        }
        guard tail.count < limit, !committed.isEmpty else { return tail }
        return String((committed.suffix(limit) + (tail.isEmpty ? "" : " " + tail)).suffix(limit))
    }

    public mutating func consume(_ event: AudioEvent) {
        switch event {
        case .partial(var segment):
            if !trackTurns { segment.words = nil }
            if segment.speechFinal == true {
                commit(segment)
            } else if !segment.value.isEmpty {
                segment.start = segment.start ?? segment.words?.first?.start ?? locked.last?.end ?? lastEnd
                if segment.isFinal == true {
                    locked.append(segment)
                    interim = nil
                } else {
                    interim = segment
                }
            }
        case .done(let snapshot):
            commit(AudioSegment(suffix(of: snapshot), start: pending.first?.start ?? lastEnd, final: true))
        default: break
        }
    }

    // A done snapshot can restate the whole recording with revised punctuation.
    // Retain the earlier speaker/timing information and reconcile just the tail.
    private func suffix(of snapshot: String) -> String {
        guard !committed.isEmpty, !snapshot.isEmpty else { return snapshot }
        func tokens(_ text: String) -> [Substring] {
            text.split { $0.isWhitespace || $0.isPunctuation }
        }
        let prior = tokens(committed)
        let all = tokens(snapshot)
        if all.starts(with: prior, by: { $0.lowercased() == $1.lowercased() }) {
            guard all.count > prior.count else { return "" }
            return String(snapshot[all[prior.count].startIndex...])
        }
        // Some final messages contain only the last utterance.
        guard let draft = pending.first, let first = tokens(draft.value).first,
              all.first?.lowercased().hasPrefix(first.lowercased()) == true else { return "" }
        return snapshot
    }

    private mutating func commit(_ final: AudioSegment) {
        let draft = pending
        locked.removeAll(keepingCapacity: true)
        interim = nil
        guard !final.value.isEmpty else {
            for segment in draft { store(segment) }
            return
        }
        var segment = final
        segment.start = final.start ?? final.words?.first?.start ?? draft.first?.start ?? lastEnd
        if final.words?.contains(where: { $0.speaker != nil }) != true {
            let words = draft.flatMap { $0.words ?? [] }
            if final.words?.isEmpty != false || words.contains(where: { $0.speaker != nil }) {
                segment.words = words
            }
        }
        store(segment)
    }

    private mutating func store(_ segment: AudioSegment) {
        if !committed.isEmpty { committed += " " }
        committed += segment.value
        if trackTurns { committedTurns += split(segment) }
        lastEnd = segment.end
    }

    private func speaker(_ id: String) -> String {
        let number = Int(id).flatMap { (0..<Int.max).contains($0) ? String($0 + 1) : nil } ?? id
        return (source == .mic ? "Mic " : "Speaker ") + number
    }

    // Split the original text, not rejoined words: keep punctuation and spacing.
    private func split(_ segment: AudioSegment) -> [Turn] {
        var result: [Turn] = []
        let text = segment.value
        var cursor = text.startIndex
        var group = cursor
        var seconds = segment.start ?? 0
        var label = source.rawValue
        var previousEnd: TimeInterval?
        func append(through end: String.Index) {
            let value = text[group..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                result.append(Turn(seconds: max(0, offset + seconds), speaker: label, text: value))
            }
        }
        for word in segment.words ?? [] {
            let token = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty,
                  let range = text.range(of: token, options: .caseInsensitive, range: cursor..<text.endIndex)
            else { continue }
            let next = word.speaker.flatMap { $0.isEmpty ? nil : speaker($0) } ?? label
            let pause = (word.start ?? 0) - (previousEnd ?? .infinity) >= 1
            if cursor == text.startIndex || label != next || pause {
                if cursor != text.startIndex {
                    append(through: range.lowerBound)
                    group = range.lowerBound
                }
                seconds = word.start ?? seconds
                label = next
            }
            cursor = range.upperBound
            previousEnd = word.end
        }
        append(through: text.endIndex)
        return result
    }

    public func turns(duration: TimeInterval) -> [Turn] {
        guard trackTurns else { return [] }
        return (committedTurns + pending.flatMap(split)).map {
            Turn(seconds: min(duration, $0.seconds), speaker: $0.speaker, text: $0.text)
        }
    }

    public static func result(_ channels: [AudioSource: AudioTranscript], mode: CaptureMode,
                              duration: TimeInterval) -> VoiceResult {
        guard mode == .call else {
            return VoiceResult(text: channels[.mic]?.text ?? "", turns: [], duration: duration)
        }
        let turns = [AudioSource.mic, .system]
            .flatMap { channels[$0]?.turns(duration: duration) ?? [] }
            .sorted { $0.seconds < $1.seconds }
        let text = turns.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
        return VoiceResult(text: text, turns: turns, duration: duration)
    }
}
