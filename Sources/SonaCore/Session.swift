import Foundation

public enum VoiceIntent: Equatable, Sendable {
    case idea, dictate, captions, call(CallCandidate?), reply(String)

    public var mode: CaptureMode {
        switch self {
        case .captions: return .captions
        case .call: return .call
        default: return .dictation
        }
    }
}

public enum SessionPhase: Equatable, Sendable {
    case idle
    case controlTest(received: Bool)
    case reading
    case consent(CallCandidate?)
    case listening(VoiceIntent)
    case working(String)
    case translation(Thought)
    case insertion(Thought, armed: Bool)
    case notice(String, problem: Bool)

    public var showsLens: Bool {
        switch self {
        case .idle, .reading: return false
        default: return true
        }
    }

    public var ownsEscape: Bool {
        switch self {
        case .idle, .notice, .controlTest: return false
        default: return true
        }
    }

    public var isTestingControl: Bool {
        if case .controlTest = self { return true }
        return false
    }

    public var canStart: Bool {
        switch self {
        case .listening, .working, .reading, .controlTest: return false
        default: return true
        }
    }

    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    public var awaitingClick: Bool {
        if case .insertion(_, true) = self { return true }
        return false
    }
}

/// A cancelled task may still deliver an AX, network, or audio callback. Only
/// the current ticket can change the destination, history or visible result.
public struct Session: Equatable {
    public private(set) var ticket: UInt64 = 0
    public private(set) var phase: SessionPhase = .idle

    public init() {}

    @discardableResult
    public mutating func begin(_ next: SessionPhase) -> UInt64 {
        ticket &+= 1
        phase = next
        return ticket
    }

    @discardableResult
    public mutating func transition(_ next: SessionPhase, for current: UInt64) -> Bool {
        guard ticket == current else { return false }
        phase = next
        return true
    }
}
