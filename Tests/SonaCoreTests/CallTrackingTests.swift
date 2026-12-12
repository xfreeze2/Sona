import XCTest
import SonaCore

final class CallTrackingTests: XCTestCase {
    private let zoom = CallCandidate(pid: 11, app: "Zoom")
    private let other = CallCandidate(pid: 22, app: "FaceTime")

    func testConfirmationRequiresConsecutiveHitsOnTheSameProcess() {
        var policy = CallPolicy()
        XCTAssertNil(policy.watching)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.watching, zoom)
        XCTAssertEqual(policy.nextDelayNanoseconds, 650_000_000)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertNil(policy.watching)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)

        let relaunched = CallCandidate(pid: 33, app: zoom.app)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(relaunched), .none)
        policy.dismiss(zoom)
        XCTAssertEqual(policy.watching, relaunched)
        XCTAssertEqual(policy.nextDelayNanoseconds, 650_000_000)
        XCTAssertEqual(policy.observe(relaunched), .offer(relaunched))
        XCTAssertEqual(policy.observe(relaunched), .none)
        XCTAssertNil(policy.following)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)
    }

    func testFirstHitPinsConfirmationAcrossAppSwitchAndOfferToleratesMisses() {
        var policy = CallPolicy()
        XCTAssertEqual(policy.observe(zoom), .none)
        let targetAfterSwitch = policy.watching ?? other
        XCTAssertEqual(policy.observe(targetAfterSwitch), .offer(zoom))
        XCTAssertEqual(policy.observe(other), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(zoom), .none)

        var elapsed: UInt64 = 0
        for expected in [CallPolicy.Change.none, .none, .withdraw] {
            XCTAssertEqual(policy.watching, zoom)
            elapsed += policy.nextDelayNanoseconds
            XCTAssertEqual(policy.observe(other), expected)
        }
        XCTAssertEqual(elapsed, 6_000_000_000)
        XCTAssertNil(policy.watching)
        XCTAssertEqual(policy.observe(other), .none)
        XCTAssertEqual(policy.observe(other), .offer(other))
    }

    func testDismissedOfferRearmsOnlyAfterThreeConsecutiveMisses() {
        var policy = CallPolicy()
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .offer(zoom))
        policy.dismiss(zoom)
        XCTAssertEqual(policy.watching, zoom)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .withdraw)
        XCTAssertNil(policy.watching)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .offer(zoom))
    }

    func testManualDetectionAndManualStopCanSuppressTheSameCall() {
        var policy = CallPolicy()
        policy.dismiss(zoom)
        XCTAssertEqual(policy.watching, zoom)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .none)

        policy.follow(zoom)
        policy.dismiss(other)
        XCTAssertEqual(policy.following, zoom)
        policy.dismiss(zoom)
        XCTAssertNil(policy.following)
        XCTAssertEqual(policy.watching, zoom)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(zoom), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(nil), .withdraw)
    }

    func testFollowingFinishesOnceAfterThreeConsecutiveMisses() {
        var policy = CallPolicy()
        policy.follow(zoom)
        XCTAssertEqual(policy.nextDelayNanoseconds, 1_500_000_000)
        XCTAssertEqual(policy.observe(nil), .none)
        XCTAssertEqual(policy.observe(other), .none)
        XCTAssertEqual(policy.observe(zoom), .none)

        var elapsed: UInt64 = 0
        for expected in [CallPolicy.Change.none, .none, .finish] {
            XCTAssertEqual(policy.watching, zoom)
            XCTAssertEqual(policy.following, zoom)
            elapsed += policy.nextDelayNanoseconds
            XCTAssertEqual(policy.observe(nil), expected)
        }
        XCTAssertEqual(elapsed, 4_500_000_000)
        XCTAssertNil(policy.watching)
        XCTAssertNil(policy.following)
        XCTAssertEqual(policy.nextDelayNanoseconds, 2_000_000_000)
        XCTAssertEqual(policy.observe(nil), .none)
    }

    func testEmptyCallsAreDiscardedRegardlessOfDurationOrSpeakerLabel() {
        let empty = VoiceResult(text: "", turns: [], duration: 30)
        let turn = Turn(seconds: 0, speaker: "Mic", text: "...")
        let labelOnly = VoiceResult(text: "Mic: ...", turns: [turn], duration: 30)
        for result in [empty, labelOnly] {
            XCTAssertFalse(CallPolicy.keep(result))
            guard case .discard = result.next(for: .call(zoom)) else { return XCTFail() }
        }
    }
}
