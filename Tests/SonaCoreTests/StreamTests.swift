import XCTest
@testable import SonaCore

final class StreamTests: XCTestCase {
    func testRoundTripSearchAndPagination() throws {
        let db = try ThoughtStore.inMemory()
        let first = Thought(created: Date(timeIntervalSince1970: 1), kind: .translation, origin: "Safari",
                            text: "Rendez-vous au café.", original: "Meet at the coffee shop.",
                            language: "en", translatedTo: "fr")
        let later = Thought(kind: .call, text: "Hello", turns: [.init(seconds: 1, speaker: "Sam", text: "Hello")],
                            duration: 90, brief: Brief(title: "Launch", summary: "A plan", actions: ["Review quotes"]))
        try db.save(first)
        try db.save(later)
        XCTAssertEqual(try db.page(limit: 1), [later])
        XCTAssertEqual(try db.page(limit: 1, offset: 1), [first])
        XCTAssertEqual(try db.page(search: "CAFE"), [first])
        XCTAssertEqual(try db.page(search: "Quotes"), [later])
        XCTAssertTrue(try db.page(search: "%' OR 1=1 --").isEmpty)
        XCTAssertTrue(try db.page(sharedOnly: true).isEmpty)
        try db.delete(first.id)
        XCTAssertNil(try db.thought(first.id))
        XCTAssertThrowsError(try db.setSharing(true, id: first.id))
    }

    func testStructuredBriefEditingAndExportKeepTheSource() throws {
        var thought = Thought(kind: .idea, text: "We should record the ferry.", shared: true)
        let brief = Brief(title: "  Crossing  ", summary: "A guide.\n", actions: ["", " Record on Friday  "])
        thought.attach(try XCTUnwrap(brief.cleaned))
        XCTAssertEqual(thought.brief?.markdown, "# Crossing\n\nA guide.\n\n## Next steps\n- Record on Friday")
        XCTAssertFalse(thought.shared)
        XCTAssertEqual(thought.text, "We should record the ferry.")
        XCTAssertNil(Brief(title: "  ", summary: "Empty title").cleaned)
        XCTAssertNil(Brief(title: "Title", summary: "\n").cleaned)
    }

    func testSharingIsRevisionSpecific() throws {
        let db = try ThoughtStore.inMemory()
        var item = Thought(kind: .idea, text: "first", shared: true)
        try db.save(item)
        XCTAssertNil(try db.thought(item.id, sharedOnly: true))
        try db.setSharing(true, id: item.id)
        item = try XCTUnwrap(db.thought(item.id))
        XCTAssertTrue(item.shared)
        item.attach(Brief(title: "Title", summary: "Summary"))
        XCTAssertFalse(item.shared)
        try db.save(item)
        XCTAssertTrue(try db.page(sharedOnly: true).isEmpty)
        item.edit("second")
        item.edit("third")
        XCTAssertEqual(item.original, "first")
        XCTAssertNil(item.brief)
    }

    func testFileReaderObservesRevocationsAndCannotWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("Stream.sqlite")
        let writer = try ThoughtStore(file: path)
        let item = Thought(kind: .idea, text: "one")
        try writer.save(item)
        let reader = try ThoughtStore(file: path, readOnly: true)
        XCTAssertThrowsError(try reader.delete(item.id))
        XCTAssertThrowsError(try reader.setSharing(true, id: item.id))
        XCTAssertThrowsError(try reader.save(item))
        try writer.setSharing(true, id: item.id)
        XCTAssertEqual(try reader.page(sharedOnly: true).count, 1)
        try writer.setSharing(false, id: item.id)
        XCTAssertTrue(try reader.page(sharedOnly: true).isEmpty)
    }

    func testStdioIsReadOnlyAndProjected() throws {
        let db = try ThoughtStore.inMemory()
        let item = Thought(kind: .dictation, origin: "HiddenApp", text: "approved", original: "privateSource",
                           turns: [.init(seconds: 0, speaker: "undisclosed", text: "raw")])
        let hidden = Thought(kind: .idea, text: "hidden")
        try db.save(item)
        try db.save(hidden)
        try db.setSharing(true, id: item.id)
        let rpc = ThoughtServer { db }
        func send(_ method: String, _ params: String = "{}") throws -> String {
            try XCTUnwrap(rpc.handle(#"{"jsonrpc":"2.0","method":"\#(method)","id":"r","params":\#(params)}"#))
        }
        XCTAssertTrue(try send("resources/list").contains("Initialize first"))
        XCTAssertTrue(try send("initialize", #"{"protocolVersion":"2025-06-18"}"#).contains("2025-06-18"))
        XCTAssertNil(rpc.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertTrue(try send("ping").contains(#""id":"r""#))
        let list = try send("resources/list")
        XCTAssertTrue(list.contains(item.id.uuidString))
        XCTAssertFalse(list.contains(hidden.id.uuidString))
        let params = #"{"uri":"sona://thought/\#(item.id)"}"#
        let read = try send("resources/read", params)
        XCTAssertTrue(read.contains("approved"))
        for secret in ["privateSource", "HiddenApp", "undisclosed", "hidden"] { XCTAssertFalse(read.contains(secret)) }
        XCTAssertTrue(try send("tools/list").contains("readOnlyHint"))
        XCTAssertTrue(try send("tools/call", #"{"name":"list_thoughts"}"#).contains("approved"))
        XCTAssertFalse(try send("tools/call", #"{"name":"read_thought","arguments":{"id":"\#(hidden.id)"}}"#).contains("hidden"))
        XCTAssertTrue(try send("tools/call", #"{"name":"delete"}"#).contains("-32602"))
        try db.setSharing(false, id: item.id)
        XCTAssertTrue(try send("resources/read", params).contains("unavailable"))
        XCTAssertTrue(try send("resources/read", #"{"uri":"file:///private"}"#).contains("-32602"))
        XCTAssertTrue(try send("resources/list", #"{"cursor":"-1"}"#).contains("-32602"))
        XCTAssertTrue(try XCTUnwrap(rpc.handle("{")).contains("-32700"))
    }
}
