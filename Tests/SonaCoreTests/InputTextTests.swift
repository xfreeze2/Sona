import XCTest
@testable import SonaCore

final class InputTextTests: XCTestCase {
    private func draft(_ text: String, range: NSRange, multiline: Bool = false,
                       destination: Destination = .prose) -> InputText? {
        InputText(selection: range, count: text.utf16.count, multiline: multiline, destination: destination) {
            (text as NSString).substring(with: $0)
        }
    }

    func testSelectedUnicodeUsesUTF16WithoutChangingBoundaries() throws {
        let text = "🙂 Say 👩🏽‍💻 café!"
        let selected = (text as NSString).range(of: "👩🏽‍💻 café")
        let target = try XCTUnwrap(draft(text, range: selected))
        XCTAssertEqual(target.textForProofreading, "👩🏽‍💻 café")
        XCTAssertEqual(target.editRange(replacing: true), selected)
        XCTAssertEqual(target.editRange(replacing: false), selected)
        XCTAssertNil(draft(text, range: NSRange(location: 1, length: 0)))
        XCTAssertNil(draft(text, range: NSRange(location: 0, length: 1)))
    }

    func testWholeDraftReplacementRequiresVerifiedExpandedRange() throws {
        let value = "A café ☕️"
        let caret = NSRange(location: 1, length: 0)
        let all = NSRange(location: 0, length: value.utf16.count)
        let target = try XCTUnwrap(draft(value, range: caret, multiline: true, destination: .chat))
        XCTAssertEqual(target.textForProofreading, value)
        XCTAssertEqual(target.editRange(replacing: false), caret)
        XCTAssertEqual(target.editRange(replacing: true), all)
        XCTAssertTrue(target.matches(selection: caret, count: all.length, replacing: false) { _ in value })
        XCTAssertFalse(target.matches(selection: caret, count: all.length, replacing: true) { _ in value })
        XCTAssertTrue(target.matches(selection: all, count: all.length, replacing: true) { _ in value })
        XCTAssertFalse(target.matches(selection: all, count: all.length, replacing: true) { _ in nil })
    }

    func testSameLengthEditsSelectionMovementAndNormalizationRejectStaleTarget() throws {
        let caret = NSRange(location: 0, length: 0)
        let value = "a\u{0301}\u{0327}"
        let reordered = "a\u{0327}\u{0301}"
        XCTAssertEqual(value, reordered)
        let target = try XCTUnwrap(draft(value, range: caret))
        XCTAssertFalse(target.matches(selection: caret, count: 3, replacing: false) { _ in reordered })
        XCTAssertFalse(target.matches(selection: caret, count: 3, replacing: false) { _ in "abc" })
        XCTAssertFalse(target.matches(selection: caret, count: 4, replacing: false) { _ in value })
        XCTAssertFalse(target.matches(selection: NSRange(location: 3, length: 0), count: 3,
                                      replacing: false) { _ in value })
    }

    func testSelectionInLongDocumentReadsOnlyTheSelection() throws {
        let selection = NSRange(location: 40_000, length: 3)
        let target = try XCTUnwrap(InputText(selection: selection, count: 900_000, multiline: true,
                                             destination: .prose) { requested in
            XCTAssertEqual(requested, selection)
            return "案内図"
        })
        XCTAssertEqual(target.textForProofreading, "案内図")
        XCTAssertEqual(target.editRange(replacing: true), selection)
        XCTAssertFalse(target.matches(selection: selection, count: 900_000, replacing: true) { _ in "案内書" })
    }

    func testDocumentCaretHasBoundedValidationButNeverWholeDocumentProofreading() throws {
        let caret = NSRange(location: 50_000, length: 0)
        let target = try XCTUnwrap(InputText(selection: caret, count: 100_000, multiline: true,
                                             destination: .prose) { requested in
            XCTAssertEqual(requested, NSRange(location: 49_968, length: 64))
            return String(repeating: "a", count: 64)
        })
        XCTAssertNil(target.textForProofreading)
        XCTAssertNil(target.editRange(replacing: true))
        XCTAssertEqual(target.editRange(replacing: false), caret)
        XCTAssertFalse(target.matches(selection: caret, count: 100_000, replacing: false) { _ in
            String(repeating: "b", count: 64)
        })
        let start = NSRange(location: 0, length: 0)
        XCTAssertNil(draft("Short document", range: start, multiline: true)?.textForProofreading)
    }

    func testRejectsInvalidRangesBeforeReadingAndTruncatedResponses() {
        for range in [NSRange(location: -1, length: 0), NSRange(location: NSNotFound, length: 1),
                      NSRange(location: 10, length: Int.max), NSRange(location: 99_999, length: 2),
                      NSRange(location: 0, length: 8_193)] {
            XCTAssertNil(InputText(selection: range, count: 100_000, multiline: true, destination: .prose) { _ in
                XCTFail("Invalid selection must not cause a text read")
                return nil
            })
        }
        XCTAssertNil(InputText(selection: NSRange(location: 0, length: 5), count: 7,
                               multiline: true, destination: .prose) { _ in "abc" })
    }

    func testEmptyOverlongSearchAndTerminalFieldsAreNotProofreadingSources() throws {
        let caret = NSRange(location: 0, length: 0)
        let empty = try XCTUnwrap(draft("", range: caret))
        XCTAssertEqual(empty.editRange(replacing: false), caret)
        XCTAssertNil(empty.editRange(replacing: true))
        XCTAssertNil(draft(" \t", range: caret)?.textForProofreading)
        XCTAssertNil(draft(String(repeating: "a", count: 4_097), range: caret)?.textForProofreading)
        XCTAssertNil(draft("query", range: caret, destination: .search)?.textForProofreading)
        XCTAssertNil(draft("echo", range: NSRange(location: 0, length: 4),
                           destination: .terminal)?.textForProofreading)
    }

    func testPasteSafetyPreservesUnicodeButRejectsCommandsAndUnsafeNewlines() {
        XCTAssertTrue(InputText.canPaste("ภาษาไทย 👩🏽‍💻 日本語", multiline: false, destination: .chat))
        XCTAssertTrue(InputText.canPaste("one\r\ntwo", multiline: true, destination: .prose))
        for lineBreak in ["\n", "\r", "\r\n", "\u{0085}", "\u{2028}", "\u{2029}"] {
            XCTAssertFalse(InputText.canPaste("text" + lineBreak, multiline: false, destination: .prose))
            XCTAssertFalse(InputText.canPaste("text" + lineBreak, multiline: true, destination: .terminal))
            XCTAssertFalse(InputText.canPaste("text" + lineBreak, multiline: true, destination: .chat))
        }
        for unsafe in ["", "   ", "a\u{0}b", "\u{001B}[1m", "\u{007F}x", "\u{000B}x"] {
            XCTAssertFalse(InputText.canPaste(unsafe, multiline: true, destination: .prose))
        }
        XCTAssertFalse(InputText.canPaste("a\tb", multiline: false, destination: .terminal))
        XCTAssertFalse(InputText.canPaste("a\u{202E}b", multiline: false, destination: .terminal))
    }

    func testTerminalNeverReadsScrollbackOrSubmitsLines() throws {
        let caret = NSRange(location: 500_000, length: 0)
        let target = try XCTUnwrap(InputText(selection: caret, count: caret.location,
                                             multiline: true, destination: .terminal) { _ in
            XCTFail("No terminal contents should be read")
            return nil
        })
        XCTAssertNil(target.textForProofreading)
        XCTAssertNil(target.editRange(replacing: true))
        XCTAssertFalse(target.matches(selection: caret, count: caret.location + 1, replacing: false) { _ in nil })
        let phrase = "a short sentence 👩🏽‍💻 with 日本語 and a café"
        let packets = try XCTUnwrap(InputText.terminalPackets(phrase))
        XCTAssertTrue(packets.allSatisfy { $0.count <= 20 })
        XCTAssertEqual(packets.map { String(decoding: $0, as: UTF16.self) }.joined(), phrase)
        for invalid in ["hi\n", "\r", "hi\t", "\u{2028}", "\u{1B}x", String(repeating: "x", count: 1_025)] {
            XCTAssertNil(InputText.terminalPackets(invalid))
        }
    }
}
