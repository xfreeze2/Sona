import Foundation

public enum Destination: Sendable {
    case prose, chat, terminal, search
}

public enum ShortcutAction: Equatable, Sendable {
    case prime, discardPrime, tap, hold, doubleTap, translate, cancel, place
}

public enum CaptureMode: Equatable, Sendable {
    case dictation, captions, call
}

public struct VoiceUpdate: Sendable {
    public let text: String
    public let source: String
    public let level: Double

    public init(text: String, source: String, level: Double) {
        self.text = text
        self.source = source
        self.level = level
    }
}

public struct VoiceResult: Sendable {
    public let text: String
    public let turns: [Turn]
    public let duration: TimeInterval
    public var interrupted = false

    public init(text: String, turns: [Turn], duration: TimeInterval) {
        self.text = text
        self.turns = turns
        self.duration = duration
    }

    public enum Next {
        case discard, save(Thought), refine
    }

    /// Never paste, translate or clean up a provisional transcript after a
    /// disconnect. Explicit cancellation bypasses this path entirely.
    public func next(for intent: VoiceIntent) -> Next {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .discard }
        switch intent {
        case .call(let call):
            guard CallPolicy.keep(self) else { return .discard }
            var notes = CallPolicy.notes(turns, fallback: text)
            if interrupted { notes.title = "Partial call notes" }
            return .save(Thought(kind: .call, origin: call?.app ?? "Manual", text: text,
                                 turns: turns, duration: duration, brief: notes))
        case .captions:
            return .save(Thought(kind: .captions, origin: interrupted ? "Partial" : "",
                                 text: text, duration: duration))
        case .idea, .dictate, .reply:
            guard interrupted else { return .refine }
            return .save(Thought(kind: .idea, origin: "Interrupted", text: text, duration: duration))
        }
    }
}

public struct TranslationSource: Sendable {
    public let text: String
    public let language: String
    public let origin: String
    public let pid: Int32

    public init(text: String, language: String, origin: String, pid: Int32) {
        self.text = text
        self.language = language
        self.origin = origin
        self.pid = pid
    }
}

public struct CallCandidate: Equatable, Sendable {
    public let pid: Int32
    public let app: String
    /// The same app may reuse a PID between discovery and consent.
    public let launched: Date?

    public init(pid: Int32, app: String, launched: Date? = nil) {
        self.pid = pid
        self.app = app
        self.launched = launched
    }
}
