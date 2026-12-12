import XCTest
import SonaCore

final class SessionTests: XCTestCase {
    func testCancelledOrReplacedResultsCannotCommit() {
        var session = Session()
        let pending = session.begin(.working("Reading"))
        session.begin(.idle)
        XCTAssertFalse(session.transition(.translation(Thought(kind: .translation, text: "late")), for: pending))
        let current = session.begin(.listening(.dictate))
        XCTAssertFalse(session.transition(.idle, for: pending))
        XCTAssertTrue(session.phase.isListening)
        XCTAssertFalse(session.phase.canStart)
        XCTAssertTrue(session.transition(.working("Finishing"), for: current))
        XCTAssertFalse(session.phase.isListening)
        XCTAssertTrue(session.phase.ownsEscape)
    }

    func testOnlyActiveInteractionsOwnEscapeAndExplicitPlacementOwnsClicks() {
        let note = Thought(kind: .dictation, text: "A sample")
        XCTAssertFalse(SessionPhase.idle.ownsEscape)
        XCTAssertFalse(SessionPhase.notice("Saved", problem: false).ownsEscape)
        XCTAssertFalse(SessionPhase.insertion(note, armed: false).awaitingClick)
        XCTAssertTrue(SessionPhase.insertion(note, armed: true).awaitingClick)
        XCTAssertTrue(SessionPhase.consent(nil).ownsEscape)
        XCTAssertEqual(VoiceIntent.reply("es").mode, .dictation)
        XCTAssertEqual(VoiceIntent.call(nil).mode, .call)
        XCTAssertEqual(VoiceIntent.captions.mode, .captions)
    }

    func testScreenReadingIsSilentUntilThereIsStrongLanguageEvidence() {
        var session = Session()
        let reading = session.begin(.reading)
        XCTAssertFalse(session.phase.showsLens)
        XCTAssertFalse(session.phase.canStart)
        XCTAssertTrue(session.phase.ownsEscape)
        XCTAssertTrue(session.transition(.idle, for: reading))
        XCTAssertFalse(session.phase.showsLens)
        let accepted = session.begin(.reading)
        XCTAssertTrue(session.transition(.working("Translating Spanish…"), for: accepted))
        XCTAssertTrue(session.phase.showsLens)
    }

    func testLensStaysWithinVisibleFrameOnEitherSideOfMainScreen() {
        let size = CGSize(width: 380, height: 110)
        for x in [-1_280.0, 0, 1_280] {
            let screen = CGRect(x: x, y: 56, width: 1280, height: 765)
            for anchor in [CGPoint(x: x, y: 56), CGPoint(x: x + 1278, y: 820)] {
                for captions in [true, false] {
                    let frame = LensPlacement.frame(size: size, anchor: anchor, visible: screen, captions: captions)
                    XCTAssertTrue(screen.insetBy(dx: 12, dy: 12).contains(frame))
                    if captions { XCTAssertEqual(frame.midX, screen.midX) }
                    else { XCTAssertFalse(frame.contains(anchor)) }
                }
            }
        }
    }
}
