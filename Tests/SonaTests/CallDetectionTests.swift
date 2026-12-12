import SonaCore
import XCTest
@testable import Sona

final class CallDetectionTests: XCTestCase {
    private let whatsapp = ReadingApplication(pid: 42, name: "WhatsApp", bundle: "net.whatsapp.WhatsApp",
                                              launched: Date(timeIntervalSince1970: 100))
    private let other = ReadingApplication(pid: 17, name: "Zoom", bundle: "us.zoom.xos", launched: nil)

    func testDiscoveryOnlyAddsNativeWhatsAppInBackground() {
        let lookalike = ReadingApplication(pid: 7, name: "WhatsApp", bundle: "net.whatsapp.WhatsApp.web", launched: nil)
        let browser = ReadingApplication(pid: 8, name: "Safari", bundle: "com.apple.Safari", launched: nil)
        let background = [lookalike, other, whatsapp, browser, whatsapp]
        XCTAssertEqual(CallDetector.targets(pinned: nil, primary: lookalike, background: background), [whatsapp])
        XCTAssertEqual(CallDetector.targets(pinned: nil, primary: browser, background: background), [browser, whatsapp])
        XCTAssertEqual(CallDetector.targets(pinned: nil, primary: whatsapp, background: background), [whatsapp])
        XCTAssertEqual(CallDetector.targets(pinned: nil, primary: nil, background: []), [])
    }

    func testPinnedAppMustStillBeTheSameProcess() {
        let relaunched = ReadingApplication(pid: whatsapp.pid, name: whatsapp.name, bundle: "net.whatsapp.WhatsApp",
                                            launched: Date(timeIntervalSince1970: 200))
        for candidate in [nil, other, relaunched] {
            XCTAssertTrue(CallDetector.targets(pinned: whatsapp.callIdentity, primary: candidate,
                                                background: [whatsapp]).isEmpty)
        }
        XCTAssertEqual(CallDetector.targets(pinned: whatsapp.callIdentity, primary: whatsapp,
                                             background: [other]), [whatsapp])
    }

    func testOnlyButtonAliasesAreReadAndNestedToolbarStaysSeparateFromComposer() {
        // Node 4 is hidden. Nodes 3 and 5 are conversation text, never sources of evidence.
        let tree = [0: [1, 2, 3, 4, 5], 1: [6, 7], 2: [8], 4: [9], 6: [10, 11, 10, 0]]
        let roles = ["AXWindow", "AXToolbar", "AXGroup", "AXStaticText", "AXGroup", "AXTextArea",
                     "AXGroup", "AXCheckBox", "AXButton", "AXButton", "AXButton", "AXMenuButton"]
        let labels = [7: ["Mute"], 8: ["Record voice message"], 9: ["Ringing"],
                      10: ["Close", "End call"], 11: ["Add participant"]]
        var queried: [Int] = []
        let buttons = CallDetector.controls(in: 0, limit: 42, available: { true }, metadata: { node in
            node == 4 ? nil : (roles[node], true)
        }, children: { tree[$0] ?? [] }, aliases: { node in
            queried.append(node)
            return labels[node] ?? []
        })
        XCTAssertEqual(queried.sorted(), [7, 8, 10, 11])
        XCTAssertTrue(ReadingCallEvidence.isActive(window: buttons, whatsApp: true))
        XCTAssertFalse(ReadingCallEvidence.isActive(window: buttons, whatsApp: false))
    }

    func testDisabledStatusStillVetoesAnOfferAndWalkRespectsItsBudget() {
        let names = ["", "Hang up", "Unmute", "Share screen", "Ringing…"]
        func walk(_ limit: Int, available: Bool = true) -> [ReadingCallEvidence.Control] {
            CallDetector.controls(in: 0, limit: limit, available: { available },
                                  metadata: { ($0 == 0 ? "AXWindow" : "AXButton", $0 != 4) },
                                  children: { _ in [1, 2, 3, 4] }, aliases: { [names[$0]] })
        }
        XCTAssertTrue(walk(6, available: false).isEmpty)
        XCTAssertEqual(walk(3).count, 2)
        let buttons = walk(5)
        XCTAssertEqual(buttons.last?.enabled, false)
        XCTAssertFalse(ReadingCallEvidence.isActive(window: buttons, whatsApp: true))
    }

    @MainActor func testOptInAndAccessibilityAreIndependentAndNoAudioStarts() async throws {
        let model = SonaModel(review: true)
        let call = whatsapp.callIdentity
        XCTAssertFalse(model.prefs.detectCalls)
        model.access.accessibility = true
        model.processProbe(call)
        XCTAssertNil(model.calls.watching)
        model.access.accessibility = false
        model.prefs.detectCalls = true
        let saved = try JSONEncoder().encode(model.prefs)
        XCTAssertTrue(Preferences.restore(saved, buildInstalled: false).detectCalls)
        XCTAssertFalse(model.callSuggestionsEnabled)
        model.processProbe(call)
        XCTAssertNil(model.calls.watching)
        model.access.accessibility = true
        XCTAssertTrue(model.callSuggestionsEnabled)
        model.processProbe(call)
        XCTAssertNil(model.suggestedCall)
        model.processProbe(call)
        XCTAssertEqual(model.suggestedCall, call)
        XCTAssertNil(model.calls.following)
        XCTAssertTrue(model.canRequestCallNotes)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.prefs.macAudio)
        XCTAssertFalse(model.canUseMacAudio)
        XCTAssertTrue(model.items.isEmpty)
    }

    @MainActor private func offered() -> SonaModel {
        let model = SonaModel(review: true)
        model.prefs.detectCalls = true
        model.access.accessibility = true
        model.processProbe(whatsapp.callIdentity)
        model.processProbe(whatsapp.callIdentity)
        return model
    }

    @MainActor func testNotNowSuppressesOfferUntilCallEnds() async {
        let model = offered()
        let call = whatsapp.callIdentity
        let ticket = model.session.begin(.working("Checking"))
        model.presentCallConsent(requested: call, detected: call, ticket: ticket)
        XCTAssertEqual(model.phase, .consent(call))
        XCTAssertFalse(model.canRequestCallNotes)
        model.cancel()
        for probe in [call, nil, nil, call, call] { model.processProbe(probe) }
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.suggestedCall)
        for _ in 0..<3 { model.processProbe(nil) }
        model.processProbe(call)
        model.processProbe(call)
        XCTAssertEqual(model.suggestedCall, call)
    }

    @MainActor func testDismissingTheStreamBannerDoesNotCancelOtherWork() async {
        let model = offered()
        model.session.begin(.notice("Ready", problem: false))
        model.endCallTracking(declined: whatsapp.callIdentity)
        model.processProbe(whatsapp.callIdentity)
        model.processProbe(whatsapp.callIdentity)
        XCTAssertNil(model.suggestedCall)
        XCTAssertEqual(model.phase, .notice("Ready", problem: false))
    }

    @MainActor func testAudioPermissionCannotOptInToMacAudio() async {
        let model = offered()
        model.access.screen = true
        XCTAssertFalse(model.canUseMacAudio)
        model.prefs.macAudio = true
        XCTAssertEqual(model.canUseMacAudio, Access.supportsMacAudio)
        model.access.screen = false
        XCTAssertFalse(model.canUseMacAudio)
        XCTAssertTrue(model.callSuggestionsEnabled)
    }

    @MainActor func testThreeMissesWithdrawPendingConsentOrStopOnlyTheTrackedCall() async {
        let call = whatsapp.callIdentity
        for phase in [SessionPhase.consent(call), .listening(.call(call)), .listening(.captions)] {
            let model = offered()
            if phase.isListening { model.calls.follow(call); model.suggestedCall = nil }
            model.session.begin(phase)
            model.processProbe(nil)
            model.processProbe(nil)
            XCTAssertEqual(model.phase, phase)
            model.processProbe(nil)
            XCTAssertNil(model.suggestedCall)
            XCTAssertNil(model.calls.following)
            switch phase {
            case .consent: XCTAssertEqual(model.phase, .idle)
            case .listening(.call): XCTAssertEqual(model.phase, .working("Finishing…"))
            default: XCTAssertEqual(model.phase, phase)
            }
            XCTAssertTrue(model.items.isEmpty)
        }
    }

    @MainActor func testStaleOrSwitchedSuggestionNeverBecomesManualCapture() async {
        let call = whatsapp.callIdentity
        for detected in [nil, other.callIdentity] {
            let model = offered()
            let ticket = model.session.begin(.working("Checking"))
            model.presentCallConsent(requested: call, detected: detected, ticket: ticket)
            guard case .notice(_, problem: true) = model.phase else { return XCTFail("Expected a failed recheck") }
            XCTAssertNil(model.suggestedCall)
            XCTAssertNil(model.calls.watching)
            model.processProbe(call)
            model.processProbe(call)
            XCTAssertEqual(model.suggestedCall, call)
            model.cancel()
            model.presentCallConsent(requested: call, detected: call, ticket: ticket)
            XCTAssertEqual(model.phase, .idle)
        }
    }

    @MainActor func testOnlyExplicitManualRequestMayOfferUntrackedNotes() async {
        let model = SonaModel(review: true)
        let ticket = model.session.begin(.working("Checking"))
        model.presentCallConsent(requested: nil, detected: nil, ticket: ticket)
        XCTAssertEqual(model.phase, .consent(nil))
        XCTAssertNil(model.calls.following)
        XCTAssertTrue(model.items.isEmpty)
    }
}
