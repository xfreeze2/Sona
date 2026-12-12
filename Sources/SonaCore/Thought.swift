import Foundation

public enum ThoughtKind: String, CaseIterable, Codable, Sendable {
    case idea, dictation, proofread, translation, captions, call
}

public struct Turn: Codable, Equatable, Sendable {
    public var seconds: TimeInterval
    public var speaker: String
    public var text: String

    public init(seconds: TimeInterval, speaker: String, text: String) {
        self.seconds = seconds
        self.speaker = speaker
        self.text = text
    }
}

public struct Brief: Codable, Equatable, Sendable {
    public var title: String
    public var summary: String
    public var decisions: [String]
    public var actions: [String]
    public var questions: [String]

    public init(title: String, summary: String, decisions: [String] = [],
                actions: [String] = [], questions: [String] = []) {
        self.title = title
        self.summary = summary
        self.decisions = decisions
        self.actions = actions
        self.questions = questions
    }

    public var cleaned: Brief? {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func lines(_ rows: [String]) -> [String] { rows.map(trim).filter { !$0.isEmpty } }
        let title = trim(title)
        let summary = trim(summary)
        guard !title.isEmpty, !summary.isEmpty else { return nil }
        return Brief(title: title, summary: summary, decisions: lines(decisions),
                     actions: lines(actions), questions: lines(questions))
    }

    public var markdown: String {
        var body = "# \(title)\n\n\(summary)"
        for (label, rows) in [("Decisions", decisions), ("Next steps", actions), ("Questions", questions)]
            where !rows.isEmpty {
            body += "\n\n## \(label)\n" + rows.map { "- \($0)" }.joined(separator: "\n")
        }
        return body
    }
}

public struct Thought: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let created: Date
    public let kind: ThoughtKind
    public let origin: String
    public var text: String
    public var original: String?
    public var language: String?
    public var translatedTo: String?
    public var turns: [Turn]
    public var duration: TimeInterval?
    public var brief: Brief?
    public var shared: Bool

    public init(id: UUID = UUID(), created: Date = Date(), kind: ThoughtKind, origin: String = "",
                text: String, original: String? = nil, language: String? = nil, translatedTo: String? = nil,
                turns: [Turn] = [], duration: TimeInterval? = nil, brief: Brief? = nil,
                shared: Bool = false) {
        self.id = id
        self.created = created
        self.kind = kind
        self.origin = origin
        self.text = text
        self.original = original
        self.language = language
        self.translatedTo = translatedTo
        self.turns = turns
        self.duration = duration
        self.brief = brief
        self.shared = shared
    }

    public mutating func edit(_ replacement: String) {
        guard replacement != text else { return }
        if original == nil { original = text }
        text = replacement
        brief = nil
        shared = false
    }

    public mutating func attach(_ newBrief: Brief?) {
        guard newBrief != brief else { return }
        brief = newBrief
        shared = false
    }
}
