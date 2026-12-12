import Foundation

/// Two matching observations before an offer; three misses before an end.
/// A single hidden toolbar must not end a call or resurface a declined offer.
public struct CallPolicy {
    public enum Change: Equatable {
        case none, offer(CallCandidate), withdraw, finish
    }

    /// Pin probes to this process from the first hit, even after dismissal.
    public private(set) var watching: CallCandidate?
    public private(set) var following: CallCandidate?
    private var confirmed = false
    private var misses = 0

    public init() {}

    public var nextDelayNanoseconds: UInt64 {
        if following != nil { return 1_500_000_000 }
        return watching != nil && !confirmed ? 650_000_000 : 2_000_000_000
    }

    public mutating func follow(_ call: CallCandidate) {
        confirm(call, following: true)
    }

    /// A manually detected call may be dismissed before the first scheduled probe.
    public mutating func dismiss(_ call: CallCandidate) {
        guard watching == nil || watching == call else { return }
        confirm(call, following: false)
    }

    private mutating func confirm(_ call: CallCandidate, following: Bool) {
        watching = call
        self.following = following ? call : nil
        confirmed = true
        misses = 0
    }

    public mutating func observe(_ probe: CallCandidate?) -> Change {
        if let watching, confirmed {
            misses = watching == probe ? 0 : misses + 1
            guard misses >= 3 else { return .none }
            let event: Change = following == nil ? .withdraw : .finish
            self = CallPolicy()
            return event
        }
        guard let probe, watching == probe else {
            watching = probe
            return .none
        }
        confirm(probe, following: false)
        return .offer(probe)
    }

    public static func keep(_ recording: VoiceResult) -> Bool {
        var remaining = recording.duration >= 8 ? 1 : 12
        func enough(_ text: String) -> Bool {
            for character in text where character.isLetter || character.isNumber {
                remaining -= 1
                if remaining == 0 { return true }
            }
            return false
        }
        return recording.turns.isEmpty ? enough(recording.text) : recording.turns.contains { enough($0.text) }
    }

    /// Extractive notes keep the speaker attached and don't invent assignees or dates.
    public static func notes(_ turns: [Turn], fallback: String) -> Brief {
        let entries = turns.isEmpty ? [Turn(seconds: 0, speaker: "", text: fallback)] : turns
        var summary: [String] = [], decisions: [String] = [], actions: [String] = [], questions: [String] = []
        for turn in entries {
            let body = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let line = (turn.speaker.isEmpty ? "" : "\(turn.speaker): ") + String(body.prefix(260))
            let lower = " " + body.lowercased().replacingOccurrences(of: "’", with: "'")
            if summary.count < 2, body.count >= 15 { summary.append(line) }
            if body.contains("?") || body.contains("？") {
                if questions.count < 8 { questions.append(line) }
            } else if [" agreed ", " decided ", " settled on ", " confirmed "].contains(where: lower.contains) {
                if decisions.count < 8 { decisions.append(line) }
            } else if [" i'll ", " i will ", " we'll ", " we will ", " follow up ", " action item "].contains(where: lower.contains) {
                if actions.count < 8 { actions.append(line) }
            }
        }
        let excerpt = summary.isEmpty ? String(fallback.prefix(260)) : summary.joined(separator: "\n")
        return Brief(title: "Call notes", summary: excerpt, decisions: decisions, actions: actions, questions: questions)
    }
}
