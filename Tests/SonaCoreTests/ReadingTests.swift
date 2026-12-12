import CoreGraphics
import SonaCore
import XCTest

final class ReadingTests: XCTestCase {
    private let spanish = "Mañana saldremos temprano para visitar el museo del centro."
    private let english = "The meeting has been moved to Friday afternoon."
    private let french = "Nous irons à la bibliothèque après le déjeuner."
    private let window = CGRect(x: -300, y: 40, width: 1000, height: 700)

    private func scores(_ text: String) -> [String: Double] {
        if text.contains("Mañana") { return ["es-MX": 0.97] }
        if text.contains("Nous") { return ["fr": 0.98] }
        return ["en": 0.99]
    }

    func testForeignProsePreservesWordingAndNormalizesTags() {
        let result = ReadingEvidence.prose(" \n\(spanish) ", nativeLanguage: "EN_us", recognize: scores)
        XCTAssertEqual(result?.language, "es")
        XCTAssertEqual(result?.text, spanish)
        XCTAssertNil(ReadingEvidence.prose(spanish, nativeLanguage: "es-ES", recognize: scores))
        XCTAssertNil(ReadingEvidence.prose(spanish, nativeLanguage: "", recognize: scores))
    }

    func testInsufficientOrConflictingModelEvidence() {
        let weak: [[String: Double]] = [
            [:], ["und": 1], ["es": 0.81], ["es": 0.5, "pt": 0.49],
            ["es": .nan], ["es": 1.2], ["ru": 0.99]
        ]
        for guess in weak {
            XCTAssertNil(ReadingEvidence.prose(spanish, nativeLanguage: "en") { _ in guess }, "\(guess)")
        }
    }

    func testDistinctScriptsAndChineseVariants() {
        let examples = [
            ("明日はみんなで新しい公園に行きましょう。", "ja"),
            ("พรุ่งนี้เราจะไปเที่ยวทะเลด้วยกันไหม", "th"),
            ("Завтра мы встретимся в библиотеке после обеда.", "ru"),
            ("سنذهب إلى الحديقة بعد انتهاء الدرس اليوم.", "ar"),
            ("내일 오후에는 공원에서 친구들을 만날 예정입니다.", "ko")
        ]
        for (text, code) in examples {
            let result = ReadingEvidence.prose(text, nativeLanguage: "en") { _ in [code: 0.98] }
            XCTAssertEqual(result?.language, code, text)
            XCTAssertNil(ReadingEvidence.prose(text, nativeLanguage: "en") { _ in ["de": 0.99] })
        }
        let chinese = "我們明天會在中央車站附近的咖啡館見面。"
        let zh: ReadingEvidence.Recognizer = { _ in ["zh-Hans": 0.27, "zh-Hant": 0.71] }
        XCTAssertEqual(ReadingEvidence.prose(chinese, nativeLanguage: "en", recognize: zh)?.language, "zh")
        XCTAssertNil(ReadingEvidence.prose(chinese, nativeLanguage: "zh-Hans", recognize: zh))
        XCTAssertNil(ReadingEvidence.prose(chinese, nativeLanguage: "ja", recognize: zh))
        XCTAssertNil(ReadingEvidence.prose(chinese, nativeLanguage: "en") { _ in ["ja": 0.99] })
    }

    func testNoiseRejectedBeforeRecognition() {
        let noise = [
            "", "ok", "谢谢你", "See you soon!", "lol brb omg idk tbh imho lmao smh",
            "File Edit View Go Window Help", "open save share copy paste cancel delete",
            "recent items\nquick actions\naccessibility preferences",
            "PROJECT SETTINGS ACTIONS ARCHIVE DOWNLOAD", "123 456 789 10:42 2026-12-12",
            "The current file is meeting-notes.pdf", "Please open /Users/Someone/Documents/notes",
            #"The file is located at C:\Windows\Documents\notes"#,
            "Visit https://example.org to learn more about the project",
            "let value = items.map { item in item.name }", "hello hello hello hello hello hello",
            String(repeating: spanish, count: 150)
        ]
        for text in noise {
            XCTAssertNil(ReadingEvidence.prose(text, nativeLanguage: "en") { _ in
                XCTFail("Unexpected recognition of \(text.prefix(70))")
                return ["es": 0.99]
            })
        }
    }

    func testMixedSelectionVersusIndependentConversationTurns() {
        // The fixture deliberately scores the whole mixed selection as Spanish.
        XCTAssertNil(ReadingEvidence.prose("\(spanish)\n\(english)", nativeLanguage: "en", recognize: scores))
        XCTAssertNil(ReadingEvidence.prose("\(spanish.dropLast()) \(english)", nativeLanguage: "en",
                                           recognize: scores))
        XCTAssertNil(ReadingEvidence.prose("\(spanish) Мы встретимся утром", nativeLanguage: "en",
                                           recognize: scores))
        let chat = ReadingEvidence.conversation([english, spanish, "ok", english],
                                                nativeLanguage: "en", recognize: scores)
        XCTAssertEqual(chat?.text, spanish)
        XCTAssertNil(ReadingEvidence.conversation([spanish, french], nativeLanguage: "en", recognize: scores))
        XCTAssertNil(ReadingEvidence.conversation(["How are", "you doing", "this morning"],
                                                   nativeLanguage: "es", recognize: scores))
    }

    private func block(_ text: String, _ x: CGFloat, _ y: CGFloat, width: CGFloat = 420,
                       primary: Bool = false, ocr: Bool = false) -> ReadingBlock {
        let rect = CGRect(x: window.minX + x, y: window.minY + y, width: width, height: 18)
        return ReadingBlock(text, frame: rect, inPrimaryPane: primary, isOCRLine: ocr)
    }

    func testConversationDiscardsForeignPreviewsChromeAndComposer() {
        let blocks = [
            block(spanish, 18, 170, width: 290), block(french, 340, 22),
            block(spanish, 340, 650), block(english, 320, 280), block(french, 250, 720)
        ]
        let parts = ReadingBody.paragraphs(blocks, in: window, surface: .conversation)
        XCTAssertEqual(parts, [english])
        XCTAssertNil(ReadingEvidence.conversation(parts, nativeLanguage: "en", recognize: scores))
    }

    func testKnownConversationPaneOutranksGeometryAndDoesNotStitchMessages() {
        let blocks = [
            block(french, 400, 208), block(spanish, 186, 290, primary: true),
            block("the other", 186, 350, primary: true), block("part of", 186, 371, primary: true),
            block("the message", 186, 392, primary: true)
        ]
        XCTAssertEqual(ReadingBody.paragraphs(blocks, in: window, surface: .conversation), [spanish])
    }

    func testWebBodyExcludesNavigationClippedTextAndDuplicateNodes() {
        let first = block(spanish, 240, 180, primary: true)
        let blocks = [block(french, 240, 280, primary: true), block(english, 120, 70),
                      first, first, block(english, 760, 130, width: 200, primary: true),
                      block(english, 380, 691, primary: true), block(english, 300, 360)]
        XCTAssertEqual(ReadingBody.paragraphs(blocks, in: window, surface: .browser), [spanish, french])
        XCTAssertTrue(ReadingBody.paragraphs([block(english, 140, 60)], in: window, surface: .browser).isEmpty)
    }

    func testWrappedOCRReassemblesOnlyAdjacentAlignedLines() {
        let blocks = [block("para visitar el museo del centro.", 200, 142, ocr: true),
                      block("Mañana saldremos temprano", 200, 120, ocr: true),
                      block("Second column", 660, 162, width: 200, ocr: true)]
        XCTAssertEqual(ReadingBody.paragraphs(blocks, in: window, surface: .document), [spanish])
    }

    func testCallsNeedIndependentControlsOnTheSameProbe() {
        for controls in [
            [["Leave meeting"], ["Unmute (⌘⇧A)"]], [["Hang up"], ["Turn off camera"]],
            [["Leave huddle"], ["Mute"]], [["End call"], ["Share screen"]],
            [["Leave"], ["Turn off microphone (⌘ + D)"]], [["Colgar"], ["Silenciar micrófono"]]
        ] {
            XCTAssertTrue(ReadingCallEvidence.isActive(controls: controls), "\(controls)")
        }
        for controls in [
            [["End call", "Mute microphone"]], [["Mute microphone"]], [["End call"]],
            [["Leave channel"], ["Mute notifications"]], [["End recording"], ["Stop video"]],
            [["Leave"], ["Mute"]], [["Call again"], ["Camera on"]]
        ] {
            XCTAssertFalse(ReadingCallEvidence.isActive(controls: controls), "\(controls)")
        }
    }

    func testPrejoinVoiceNotesAndDictationVetoOtherwisePlausibleControls() {
        for action in ["Ask to join", "Join now", "Join meeting", "Join with video", "Leave waiting room",
                       "Send voice message", "Record voice note", "Voice-to-text",
                       "Stop dictation", "Speech to text", "Cancel audio message"] {
            XCTAssertFalse(ReadingCallEvidence.isActive(controls: [["Leave call"], ["Mute"], [action]]), action)
        }
    }
}
