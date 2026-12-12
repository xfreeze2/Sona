import XCTest
import SonaCore
@testable import Sona

final class WritingTests: XCTestCase {
    func testFirstRunWithBuildNeedsNoKeyOrCloudSpeech() {
        let prefs = Preferences.restore(nil, buildInstalled: true)
        XCTAssertEqual(prefs.writing, .build)
        XCTAssertFalse(prefs.hasKey)
        XCTAssertFalse(prefs.useCloudSpeech)
        XCTAssertFalse(prefs.cleanGrammar)
        XCTAssertNil(WritingService(provider: prefs.writing, buildInstalled: true, hasKey: false).issue)
        XCTAssertEqual(Preferences.restore(nil, buildInstalled: false).writing, .local)
    }

    func testLegacyPreferencesKeepSetupDictionaryAndProviderConsent() throws {
        var old = Preferences()
        old.finishedSetup = true
        old.lexicon = "so nah = Sona"
        old.shortcuts = true
        let original = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("writingChoice"))
        let migrated = Preferences.restore(original, buildInstalled: true)
        XCTAssertTrue(migrated.finishedSetup && migrated.shortcuts)
        XCTAssertEqual(migrated.lexicon, old.lexicon)
        XCTAssertEqual(migrated.writing, .build)

        old.hasKey = true
        old.cleanGrammar = true
        old.useCloudSpeech = true
        let api = Preferences.restore(try JSONEncoder().encode(old), buildInstalled: true)
        XCTAssertEqual(api.writing, .api)
        XCTAssertTrue(api.useCloudSpeech && api.cleanGrammar)
    }

    func testProviderChangesDoNotTransferAutomaticCleanupPermission() throws {
        var prefs = Preferences.restore(nil, buildInstalled: true)
        prefs.hasKey = true
        prefs.cleanGrammar = true
        prefs.writing = .api
        XCTAssertFalse(prefs.cleanGrammar)
        prefs.cleanGrammar = true
        prefs.writing = .local
        XCTAssertFalse(prefs.cleanGrammar)
        let restored = Preferences.restore(try JSONEncoder().encode(prefs), buildInstalled: true)
        XCTAssertEqual(restored.writing, .local)
        XCTAssertTrue(restored.hasKey)
    }

    func testKeyRemovalDoesNotDisableBuildOrRedirectRequests() throws {
        var prefs = Preferences.restore(nil, buildInstalled: true)
        prefs.hasKey = true
        prefs.useCloudSpeech = true
        prefs.cleanGrammar = true
        prefs.forgetKey()
        XCTAssertEqual(prefs.writing, .build)
        XCTAssertTrue(prefs.cleanGrammar)
        XCTAssertFalse(prefs.hasKey || prefs.useCloudSpeech)
        prefs.hasKey = true
        prefs.writing = .api
        prefs.cleanGrammar = true
        prefs.forgetKey()
        XCTAssertEqual(prefs.writing, .local)
        XCTAssertFalse(prefs.cleanGrammar)
        XCTAssertEqual(Preferences.restore(try JSONEncoder().encode(prefs), buildInstalled: true).writing, .local)
    }

    func testUnavailableProviderNeverUsesAnotherAccount() async throws {
        let build = WritingService(provider: .build, buildInstalled: false, hasKey: true)
        do {
            _ = try await build.run(.brief, text: "This stays on the Mac.")
            XCTFail("Unexpected API fallback")
        } catch BuildFailure.missing {}
        let api = WritingService(provider: .api, buildInstalled: true, hasKey: false)
        do {
            _ = try await api.run(.translate(to: "it"), text: "This stays on the Mac.")
            XCTFail("Unexpected Build fallback")
        } catch ProviderError.missingKey {}
    }

    func testLocalModeStillProofreadsButNeverRequestsRemoteWriting() async throws {
        let local = WritingService(provider: .local, buildInstalled: true, hasKey: true)
        let edited = try await local.run(.proofread, text: "hello  world !")
        XCTAssertEqual(edited, .text("Hello world!"))
        for task in [ModelTask.brief, .translate(to: "en"), .cleanup] {
            do {
                _ = try await local.run(task, text: "A sample.")
                XCTFail("Local mode should not allow the request")
            } catch ProviderError.writingOff {}
        }
    }
}
