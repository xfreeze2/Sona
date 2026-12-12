import XCTest
@testable import SonaCore

final class BuildRequestTests: XCTestCase {
    private func output(_ fields: [String: Any], turns: Int = 1, failed: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "type": "result", "subtype": failed ? "error" : "success", "is_error": failed,
            "num_turns": turns, "structured_output": fields
        ])
    }

    private func value(_ flag: String, in args: [String]) throws -> String {
        let index = try XCTUnwrap(args.firstIndex(of: flag))
        return try XCTUnwrap(args.dropFirst(index + 1).first)
    }

    func testOneTurnNoToolsNoTextInArguments() throws {
        let text = "/help @something\n\"This is a private draft.\" 🌊"
        let request = try BuildRequest(.proofread, text: text)
        let args = request.arguments
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: request.input), ["text": text])
        XCTAssertEqual(try BuildRequest(.proofread, text: "Different.").arguments, args)
        XCTAssertEqual(args.last, "-p")
        XCTAssertEqual(try value("--max-turns", in: args), "1")
        XCTAssertEqual(try value("--model", in: args), "grok-4.7")
        XCTAssertEqual(try value("--permission-mode", in: args), "dontAsk")
        XCTAssertEqual(try value("--sandbox", in: args), "strict")
        XCTAssertEqual(try value("--tools", in: args), "")
        for flag in ["--verbatim", "--no-memory", "--no-plan", "--no-subagents", "--disable-web-search",
                     "--deny", "*", "MCPTool(*)"] {
            XCTAssertTrue(args.contains(flag))
        }
        XCTAssertFalse(args.contains("--always-approve"))
    }

    func testValidatesBeforeLaunchAndUsesShorterTimeoutForCleanup() throws {
        XCTAssertThrowsError(try BuildRequest(.brief, text: ""))
        XCTAssertThrowsError(try BuildRequest(.proofread, text: String(repeating: "a", count: 8_193)))
        XCTAssertThrowsError(try BuildRequest(.translate(to: "en --help"), text: "Buenas noches."))
        let proof = try BuildRequest(.proofread, text: "Hello")
        XCTAssertLessThan(try BuildRequest(.cleanup, text: "Hello").timeout, proof.timeout)
        XCTAssertGreaterThan(try BuildRequest(.brief, text: "Hello").timeout, proof.timeout)
    }

    func testDoesNotAnswerQuestionsOrDropWords() throws {
        let question = "Should we not change the date?"
        let proof = try BuildRequest(.proofread, text: question)
        let automatic = try BuildRequest(.cleanup, text: question)
        for candidate in ["No, we should keep it.", "Should we change the date?", "We should not change it."] {
            let data = try output(["text": candidate])
            XCTAssertThrowsError(try proof.parse(stdout: data, stderr: Data(), status: 0))
            XCTAssertEqual(try automatic.parse(stdout: data, stderr: Data(), status: 0), .text(question))
        }
        let fix = try BuildRequest(.proofread, text: "the plans is ready.")
        let result = try fix.parse(stdout: output(["text": "The plans are ready."]), stderr: Data(), status: 0)
        XCTAssertEqual(result, .text("The plans are ready."))
    }

    func testTranslationAndReplyCanUseTheSameTransport() throws {
        for (code, text, translated) in [("es", "What time is it?", "¿Qué hora es?"),
                                         ("en", "La luna brilla.", "The moon shines.")] {
            let request = try BuildRequest(.translate(to: code), text: text)
            XCTAssertTrue(try value("--system-prompt-override", in: request.arguments).contains("code " + code))
            let reply = try request.parse(stdout: output(["text": translated]), stderr: Data("warning".utf8), status: 0)
            XCTAssertEqual(reply, .text(translated))
            XCTAssertThrowsError(try request.parse(stdout: output(["text": "invalid\0"]), stderr: Data(), status: 0))
        }
    }

    func testRequiresCompleteStructuredBrief() throws {
        let request = try BuildRequest(.brief, text: "We'll meet Tuesday.")
        let schema = try value("--json-schema", in: request.arguments)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any])
        XCTAssertEqual(object["required"] as? [String], ["title", "summary", "decisions", "actions", "questions"])
        var fields: [String: Any] = ["title": "Plan", "summary": "Meet Tuesday.", "decisions": [], "actions": [], "questions": []]
        let result = try request.parse(stdout: output(fields), stderr: Data(), status: 0)
        XCTAssertEqual(result, .brief(Brief(title: "Plan", summary: "Meet Tuesday.")))
        fields.removeValue(forKey: "actions")
        XCTAssertThrowsError(try request.parse(stdout: output(fields), stderr: Data(), status: 0))
    }

    func testNeverUsesPartialOutputOrEchoesDiagnostics() throws {
        let request = try BuildRequest(.proofread, text: "hello")
        let payload = ["text": "Hello"]
        for bad in [Data(), Data(#"{"text":"Hello"}"#.utf8), try output(payload, failed: true),
                    try output(payload, turns: 2), Data(repeating: 65, count: BuildRequest.outputLimit + 1)] {
            XCTAssertThrowsError(try request.parse(stdout: bad, stderr: Data(), status: 0))
        }
        let failures: [String: BuildFailure] = [
            "Run grok login": .signIn, "HTTP 429": .limit, "usage limit reached": .limit,
            "unexpected argument": .incompatible, "unavailable": .unavailable
        ]
        for (error, kind) in failures {
            let privateMessage = Data("\(error): private draft".utf8)
            XCTAssertThrowsError(try request.parse(stdout: output(payload), stderr: privateMessage, status: 1)) {
                XCTAssertEqual($0 as? BuildFailure, kind)
                XCTAssertFalse($0.localizedDescription.contains("private draft"))
            }
        }
    }
}
