import XCTest
@testable import SonaCore

final class WordsTests: XCTestCase {
    func testExactLexiconBoundariesLongestFirstNoCascading() {
        let lexicon = Lexicon("so = So\nso nah = Sona\nSona = Sonar\nswift ui = SwiftUI\nC++\nA.B = $value\n = skip")
        XCTAssertEqual(lexicon.apply(to: "So nah, SONAtas, Swift UI, c++ and A.B."),
                       "Sona, SONAtas, SwiftUI, C++ and $value.")
        XCTAssertEqual(Lexicon("zürich = Zürich").apply(to: "in zürich"), "in Zürich")
    }

    func testSelfCorrectionHasLocalScope() {
        let samples = [
            "Book Tuesday, wait, I meant Thursday.": "Book Thursday.",
            "Let's go to New York. Wait I meant Los Angeles.": "Let's go to Los Angeles.",
            "Send it at 4 pm, wait, I meant 5 pm.": "Send it at 5 pm.",
            "Keep this. I can go. Wait, I meant I can't go.": "Keep this. I can't go.",
            "Send to Pat, wait I meant Jack, wait I meant Mia!": "Send to Mia!",
            "We can wait until tomorrow.": "We can wait until tomorrow.",
            "Wait, I meant": "Wait, I meant"
        ]
        for (spoken, fixed) in samples {
            XCTAssertEqual(Dictation.prepare(spoken, lexicon: Lexicon()), fixed, spoken)
        }
    }

    func testTerminalChatSearchAndShortPhrasePunctuation() {
        for type in [Destination.chat, .terminal, .search] {
            XCTAssertEqual(Dictation.format(" Can you send that file later. ", for: type), "Can you send that file later")
            for text in ["Ready?", "Yes!", "Maybe...", "In the U.S.", "Wait…", "3.14"] {
                XCTAssertEqual(Dictation.format(text, for: type), text)
            }
        }
        XCTAssertEqual(Dictation.format("A fresh start.", for: .prose), "A fresh start")
        XCTAssertEqual(Dictation.format("We can finish the entire draft tomorrow.", for: .prose),
                       "We can finish the entire draft tomorrow.")
    }

    func testConservationBeatsSimilarity() {
        let source = "Should we not change the Start button on Friday at 4:30?"
        for wrong in ["We should change the Start button on Friday.",
                      "Should we change the Start button on Friday at 4:30?",
                      "Should we not change the Stop button on Friday at 4:30?",
                      "Should we not change the Start button on Friday at 4:31?",
                      source + " Yes.", "Sorry, I can't help with that.", String(source.dropLast())] {
            XCTAssertFalse(GrammarGuard.accepts(wrong, for: source), wrong)
        }
        XCTAssertFalse(GrammarGuard.accepts("No", for: "Go?"))
        XCTAssertFalse(GrammarGuard.accepts("Open a.txt", for: "Open A.txt"))
        XCTAssertFalse(GrammarGuard.accepts("Pay 500", for: "Pay -500"))
        XCTAssertTrue(GrammarGuard.accepts("Where is my order?", for: "where is my order"))
        XCTAssertTrue(GrammarGuard.accepts("The plans are ready.", for: "the plans is ready"))
        XCTAssertFalse(GrammarGuard.accepts("Please fix this.", for: "Please fix tihs."))
        XCTAssertTrue(GrammarGuard.accepts("Please fix this.", for: "Please fix tihs.", explicit: true))
        XCTAssertEqual(Dictation.localProofread("hello  there ! i can go."), "Hello there! I can go.")
    }

    func testQuestionMarksSurviveCleanupInOtherScripts() {
        for question in ["明天去吗？", "هل نلتقي غدًا؟", "¿Vamos mañana?"] {
            XCTAssertTrue(GrammarGuard.accepts(question, for: question))
            XCTAssertFalse(GrammarGuard.accepts(String(question.dropLast()) + ".", for: question))
        }
    }

    private func response(_ object: [String: Any], finish: String = "stop") throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: object)
        let message = ["content": String(decoding: json, as: UTF8.self)]
        return try JSONSerialization.data(withJSONObject: ["choices": [["message": message, "finish_reason": finish]]])
    }

    func testModelBoundaryKeepsDataSeparateAndRejectsUnsafeEdits() throws {
        let text = "What time is it?"
        let data = try ModelTask.cleanup.requestBody(for: text)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let messages = try XCTUnwrap(request["messages"] as? [[String: String]])
        XCTAssertEqual(messages.last?["content"], text)
        XCTAssertEqual(request["model"] as? String, ModelTask.model)
        let wrong = try response(["text": "It is nine."])
        XCTAssertEqual(try ModelTask.cleanup.parse(wrong, original: text), .text(text))
        XCTAssertThrowsError(try ModelTask.proofread.parse(wrong, original: text))
        XCTAssertThrowsError(try ModelTask.translate(to: "en; prompt").requestBody(for: text))
        let translation = try response(["text": "¿Qué hora es?"])
        XCTAssertEqual(try ModelTask.translate(to: "es").parse(translation, original: text), .text("¿Qué hora es?"))
        XCTAssertThrowsError(try ModelTask.brief.parse(wrong, original: text))
        let brief: [String: Any] = ["title": "A title", "summary": "A fact", "questions": [], "decisions": [], "actions": []]
        XCTAssertEqual(try ModelTask.brief.parse(response(brief), original: text),
                       .brief(Brief(title: "A title", summary: "A fact")))
        XCTAssertThrowsError(try ModelTask.brief.parse(response(brief, finish: "length"), original: text))
    }

    func testProbeDebounceAndAutoStop() {
        let zoom = CallCandidate(pid: 3, app: "Zoom")
        var policy = CallPolicy()
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .offer(zoom))
        XCTAssertEqual(policy.observe(zoom), .none)
        policy.follow(zoom)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .finish)
        XCTAssertNil(policy.following)
    }

    func testKeepMeaningfulCallsOnlyAndExtractNotesWithoutInventingOwners() {
        XCTAssertFalse(CallPolicy.keep(.init(text: "", turns: [], duration: 12)))
        XCTAssertFalse(CallPolicy.keep(.init(text: "Mic: yes", turns: [], duration: 2)))
        let turns: [Turn] = [.init(seconds: 0, speaker: "Mic", text: "I'll check the date."),
                             .init(seconds: 4, speaker: "Mac", text: "We agreed to send the draft."),
                             .init(seconds: 7, speaker: "Mic", text: "Who can check it?")]
        XCTAssertTrue(CallPolicy.keep(.init(text: "", turns: turns, duration: 10)))
        let notes = CallPolicy.notes(turns, fallback: "")
        XCTAssertEqual(notes.actions, ["Mic: I'll check the date."])
        XCTAssertEqual(notes.decisions, ["Mac: We agreed to send the draft."])
        XCTAssertEqual(notes.questions, ["Mic: Who can check it?"])
    }
}
