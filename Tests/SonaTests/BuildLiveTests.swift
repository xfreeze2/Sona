#if SONA_LIVE_BUILD
import XCTest
import SonaCore
@testable import Sona

/// Opt-in only. These two examples use the signed-in CLI's plan and appear in its history.
final class BuildLiveTests: XCTestCase {
    private let writer = WritingService(provider: .build, buildInstalled: GrokBuild.executable != nil, hasKey: false)

    func testTranslationWithoutKey() async throws {
        let output = try await writer.run(.translate(to: "en"), text: "La luna brilla sobre el río.")
        guard case .text(let text) = output else { return XCTFail("No translation") }
        XCTAssertTrue(text.localizedCaseInsensitiveContains("moon"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("river"))
    }

    func testBriefWithoutKey() async throws {
        let notes = "We decided to record the ferry bell on Friday. Mia will bring the recorder. Which pier should we use?"
        let output = try await writer.run(.brief, text: notes)
        guard case .brief(let brief) = output else { return XCTFail("No structured brief") }
        XCTAssertTrue(brief.markdown.localizedCaseInsensitiveContains("Friday"))
        XCTAssertTrue(brief.actions.contains { $0.contains("Mia") })
        XCTAssertTrue(brief.questions.contains { $0.localizedCaseInsensitiveContains("pier") })
    }
}
#endif
