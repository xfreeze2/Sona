import Foundation

public enum BuildFailure: LocalizedError, Equatable {
    case missing, signIn, limit, incompatible, unavailable, timeout

    public var errorDescription: String? {
        switch self {
        case .missing: return "Install the Grok Build CLI, then run grok login in Terminal."
        case .signIn: return "Sign in with grok login in Terminal, then try again."
        case .limit: return "Grok Build reached a usage limit. Check your plan or try again later."
        case .incompatible: return "Check your Grok Build CLI version and Grok 4.7 access."
        case .unavailable: return "Grok Build didn’t respond. Check your connection and try again."
        case .timeout: return "Grok Build took too long. Try again in a moment."
        }
    }

    /// CLI diagnostics can contain private text. Show only a known, actionable message.
    static func classify(_ diagnostics: Data, _ output: Data) -> Self {
        let message = String(decoding: diagnostics.prefix(16_384) + [10] + output.prefix(4_096), as: UTF8.self).lowercased()
        if ["rate limit", "usage limit", "quota", "http 429", "status 429", "out of credits"].contains(where: message.contains) {
            return .limit
        }
        if ["grok login", "sign in", "not logged in", "unauthorized", "unauthenticated",
            "authentication required", "http 401", "status 401"].contains(where: message.contains) { return .signIn }
        if ["unexpected argument", "unrecognized option", "unknown model", "invalid model",
            "model not available"].contains(where: message.contains) { return .incompatible }
        return .unavailable
    }
}

/// One headless Grok Build request. The CLI owns sign-in; no credentials or
/// user-provided text belong in the process arguments.
public struct BuildRequest: Sendable {
    public static let outputLimit = 1_048_576
    public let arguments: [String]
    public let input: Data
    public let timeout: TimeInterval
    private let task: ModelTask
    private let original: String

    public init(_ task: ModelTask, text: String) throws {
        let instruction = try task.instruction(for: text)
        self.task = task
        original = text
        input = try JSONEncoder().encode(["text": text])
        let schema: String
        if case .brief = task {
            timeout = 90
            schema = """
            {"type":"object","additionalProperties":false,"required":["title","summary","decisions","actions","questions"],
             "properties":{"title":{"type":"string"},"summary":{"type":"string"},
             "decisions":{"type":"array","items":{"type":"string"}},"actions":{"type":"array","items":{"type":"string"}},
             "questions":{"type":"array","items":{"type":"string"}}}}
            """
        } else {
            if case .cleanup = task { timeout = 12 } else { timeout = 60 }
            schema = #"{"type":"object","properties":{"text":{"type":"string"}},"required":["text"],"additionalProperties":false}"#
        }
        arguments = [
            "--model", "grok-4.7", "--effort", "low", "--verbatim", "--max-turns", "1",
            "--no-plan", "--no-memory", "--no-subagents", "--disable-web-search",
            "--tools", "", "--deny", "*", "--deny", "MCPTool(*)", "--permission-mode", "dontAsk", "--sandbox", "strict",
            "--system-prompt-override", "Operate only on the text string in the input JSON object. " + instruction,
            "--json-schema", schema, "-p"
        ]
    }

    public func parse(stdout: Data, stderr: Data, status: Int32) throws -> ModelTask.Output {
        guard status == 0 else { throw BuildFailure.classify(stderr, stdout) }
        guard stdout.count <= Self.outputLimit,
              let envelope = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any],
              envelope["type"] as? String == "result" else { throw ModelTask.Failure.response }
        guard envelope["is_error"] as? Bool == false, envelope["subtype"] as? String == "success"
        else { throw BuildFailure.classify(stderr, stdout) }
        guard envelope["num_turns"] as? Int == 1, let payload = envelope["structured_output"] as? [String: Any]
        else { throw ModelTask.Failure.response }
        return try task.parseContent(JSONSerialization.data(withJSONObject: payload), original: original)
    }
}
