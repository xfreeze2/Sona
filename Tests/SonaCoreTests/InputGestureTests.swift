import XCTest
@testable import SonaCore

final class InputGestureTests: XCTestCase {
    private var input = InputGesture()

    private func control(_ key: InputGesture.Key = .leftControl, at start: TimeInterval = 0,
                         duration: TimeInterval = 0.05) -> [ShortcutAction] {
        input.flagsChanged(key, held: .control, at: start)
            + input.flagsChanged(key, held: [], at: start + duration)
    }

    func testSingleReleasePrimesThenCommitsOnce() throws {
        XCTAssertNil(input.deadline)
        XCTAssertFalse(input.needsEscape)
        XCTAssertEqual(control(.rightControl), [.prime])
        XCTAssertTrue(input.needsEscape)
        XCTAssertEqual(try XCTUnwrap(input.deadline), 0.280, accuracy: 0.00001)
        XCTAssertEqual(input.expire(at: 0.279), [])
        XCTAssertEqual(input.expire(at: 0.281), [.tap])
        XCTAssertEqual(input.expire(at: 1), [])
        XCTAssertNil(input.deadline)
        XCTAssertFalse(input.needsEscape)
    }

    func testSecondPressReservesDoubleTapUntilCleanRelease() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.flagsChanged(.rightControl, held: .control, at: 0.270), [])
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.expire(at: 0.290), [])
        XCTAssertEqual(input.flagsChanged(.rightControl, held: [], at: 0.320), [.discardPrime, .doubleTap])
        XCTAssertEqual(input.expire(at: 1), [])
        XCTAssertFalse(input.needsEscape)
    }

    func testDelayedTimerDoesNotCreateFalseDoubleTap() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 0.29), [.tap])
        XCTAssertEqual(input.expire(at: 0.30), [])
    }

    func testHoldCommitsOnlyAtReleaseAndOverridesDoubleTap() {
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 0), [])
        XCTAssertEqual(input.expire(at: 1), [])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 1.5), [.hold])
        XCTAssertEqual(control(at: 2, duration: 0.419), [.prime])
        XCTAssertEqual(control(at: 2.6, duration: 0.420), [.discardPrime, .hold])
        XCTAssertNil(input.deadline)
    }

    func testActiveStopsWithoutPrimingAndTransitionsDropStaleGestures() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.setActive(true), [.discardPrime])
        XCTAssertEqual(input.setActive(true), [])
        XCTAssertEqual(input.expire(at: 1), [])
        XCTAssertEqual(control(.rightControl, at: 1.1), [.tap])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 2), [])
        XCTAssertEqual(input.setActive(false), [])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 2.1), [])
        XCTAssertEqual(control(at: 3), [.prime])
    }

    func testOptionControlRequiresBothReleasesInEitherOrderOnEitherSide() {
        for ctrl in [InputGesture.Key.leftControl, .rightControl] {
            for alt in [InputGesture.Key.leftOption, .rightOption] {
                for controlFirst in [true, false] {
                    for controlLast in [true, false] {
                        let first = input.flagsChanged(controlFirst ? ctrl : alt,
                                                       held: controlFirst ? .control : .option, at: 1)
                        XCTAssertEqual(first, [])
                        XCTAssertEqual(input.flagsChanged(controlFirst ? alt : ctrl,
                                                          held: [.control, .option], at: 1.06), [])
                        XCTAssertEqual(input.flagsChanged(controlLast ? alt : ctrl,
                                                          held: controlLast ? .control : .option, at: 1.18), [])
                        XCTAssertEqual(input.flagsChanged(controlLast ? ctrl : alt, held: [], at: 1.2), [.translate])
                        XCTAssertNil(input.deadline)
                    }
                }
            }
        }
    }

    func testAControlOptionHoldIsNotATranslationRequest() {
        for second in [0.08, 0.6] {
            XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 0), [])
            XCTAssertEqual(input.flagsChanged(.rightOption, held: [.control, .option], at: second), [])
            XCTAssertEqual(input.flagsChanged(.leftControl, held: .option, at: 1), [])
            XCTAssertEqual(input.flagsChanged(.rightOption, held: [], at: 1.1), [])
        }
    }

    func testOptionOnlyCancelsPrimeAndASecondTapCanBecomeAChord() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.flagsChanged(.leftOption, held: .option, at: 0.1), [.discardPrime])
        XCTAssertEqual(input.flagsChanged(.leftOption, held: [], at: 0.2), [])
        XCTAssertEqual(control(at: 1), [.prime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 1.1), [])
        XCTAssertEqual(input.flagsChanged(.leftOption, held: [.control, .option], at: 1.2), [.discardPrime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .option, at: 1.3), [])
        XCTAssertEqual(input.flagsChanged(.leftOption, held: [], at: 1.4), [.translate])
    }

    func testOtherModifiersOverlapsAndMismatchedReleasesNeverCommit() {
        let traces: [[(InputGesture.Key, InputGesture.Flags)]] = [
            [(.leftControl, .control), (.other, [.other, .control]), (.other, .control), (.leftControl, [])],
            [(.leftControl, [.control, .other]), (.other, .control), (.leftControl, [])],
            [(.leftControl, .control), (.rightControl, .control), (.rightControl, .control), (.leftControl, [])],
            [(.leftControl, .control), (.rightControl, [])],
            [(.rightControl, [])],
            [(.leftOption, .option), (.rightControl, [.control, .option]), (.rightControl, .option),
             (.rightControl, [.control, .option]), (.leftOption, .control), (.rightControl, [])]
        ]
        for trace in traces {
            for (index, event) in trace.enumerated() {
                XCTAssertEqual(input.flagsChanged(event.0, held: event.1, at: Double(index)), [])
            }
            XCTAssertNil(input.deadline)
        }
    }

    func testInterceptedKeyScrollAndPointerActivityVetoGesturesAndPendingTaps() {
        for activity in [InputGesture.Activity(other: 1), .init(leftButton: 1), .init(motion: 1)] {
            input = InputGesture()
            XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 0), [])
            XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 2, activity: activity), [])
            XCTAssertEqual(control(at: 3), [.prime])
            XCTAssertEqual(input.expire(at: 4, activity: activity), [.discardPrime])
            XCTAssertNil(input.deadline)
            XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 5), [])
            XCTAssertEqual(input.flagsChanged(.rightOption, held: [.control, .option], at: 5.1), [])
            XCTAssertEqual(input.flagsChanged(.rightOption, held: .control, at: 6, activity: activity), [])
            XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 7, activity: activity), [])
        }
    }

    func testDirtySecondPressDiscardsPrimeWithoutStartingAnything() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 0.12), [])
        XCTAssertEqual(input.interrupt(), [.discardPrime])
        XCTAssertEqual(input.interrupt(), [])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 4), [])
        XCTAssertEqual(input.expire(at: 5), [])
        XCTAssertEqual(control(at: 6), [.prime])
    }

    func testEscapeOnlyOwnsFreshPlainDownAndItsRepeatsAndRelease() {
        XCTAssertFalse(input.escape(down: true, plain: true).swallow)
        XCTAssertEqual(input.setActive(true), [])
        XCTAssertFalse(input.escape(down: true, plain: true, repeated: true).swallow)
        XCTAssertFalse(input.escape(down: false, plain: true).swallow)
        XCTAssertFalse(input.escape(down: true, plain: false).swallow)
        XCTAssertFalse(input.escape(down: false, plain: true).swallow)
        let down = input.escape(down: true, plain: true)
        XCTAssertTrue(down.swallow)
        XCTAssertEqual(down.actions, [.cancel])
        XCTAssertEqual(input.setActive(false), [])
        XCTAssertTrue(input.needsEscape)
        let repeated = input.escape(down: true, plain: true, repeated: true)
        XCTAssertTrue(repeated.swallow)
        XCTAssertEqual(repeated.actions, [])
        XCTAssertTrue(input.escape(down: false, plain: false).swallow)
        XCTAssertFalse(input.needsEscape)
        XCTAssertFalse(input.escape(down: false, plain: true).swallow)
    }

    func testEscapeDuringPrimeAndTapReset() {
        XCTAssertEqual(control(), [.prime])
        XCTAssertEqual(input.escape(down: true, plain: true).actions, [.cancel])
        XCTAssertEqual(input.expire(at: 1), [])
        XCTAssertEqual(input.reset(), [])
        XCTAssertFalse(input.needsEscape)
        XCTAssertEqual(control(at: 2), [.prime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: .control, at: 2.1), [])
        XCTAssertEqual(input.reset(), [.discardPrime])
        XCTAssertEqual(input.flagsChanged(.leftControl, held: [], at: 3), [])
        XCTAssertEqual(input.expire(at: 4), [])
    }

    func testPlacementWaitsForACompleteOrdinaryClickAndFocus() {
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 0), [])
        input.awaitingClick = true
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 0.1), [])
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.leftButton(down: true, ordinary: false, at: 1), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 1.1), [])
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 2), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 2.1, activity: .init(leftButton: 2)), [])
        XCTAssertEqual(input.expire(at: 2.21), [])
        XCTAssertEqual(input.expire(at: 2.23, activity: .init(leftButton: 2, motion: 7)), [.place])
        XCTAssertEqual(input.expire(at: 3), [])
    }

    func testInterveningInterceptedClickOrEscapeAbortsPlacement() {
        XCTAssertEqual(input.setActive(true), [])
        input.awaitingClick = true
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 0), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 0.05), [])
        XCTAssertEqual(input.expire(at: 0.2, activity: .init(leftButton: 2)), [])
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 1), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 1.05), [])
        XCTAssertEqual(input.escape(down: true, plain: true).actions, [.cancel])
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.expire(at: 1.2), [])
    }

    func testAutoReplyRejectsAnInterveningChatSwitchEvenWhenTheComposerIsReused() {
        typealias Activity = InputGesture.Activity
        let original = Activity(other: 12, leftButton: 8)
        let replyClick = Activity(other: 12, leftButton: 10, motion: 51)
        XCTAssertTrue(replyClick.unchanged(since: original, allowingLensClick: true))
        XCTAssertFalse(replyClick.unchanged(since: original))
        XCTAssertTrue(Activity(other: 12, leftButton: 10, motion: 110).unchanged(since: replyClick))
        for invalid in [Activity(other: 12, leftButton: 12), .init(other: 13, leftButton: 10),
                        .init(other: 12, leftButton: 0)] {
            XCTAssertFalse(invalid.unchanged(since: original, allowingLensClick: true))
        }
    }

    func testInterruptedDragTypingAndDismissalCancelPlacement() {
        input.awaitingClick = true
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 1), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 1.1, activity: .init(other: 1)), [])
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 2), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 2.1), [])
        XCTAssertEqual(input.expire(at: 3, activity: .init(other: 1)), [])
        XCTAssertEqual(input.leftButton(down: true, ordinary: true, at: 4), [])
        XCTAssertEqual(input.leftButton(down: false, ordinary: true, at: 4.1), [])
        input.awaitingClick = false
        XCTAssertNil(input.deadline)
        XCTAssertEqual(input.expire(at: 5), [])
    }
}
