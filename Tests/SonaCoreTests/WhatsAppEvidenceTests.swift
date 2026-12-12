import SonaCore
import XCTest

final class WhatsAppEvidenceTests: XCTestCase {
    private typealias Control = ReadingCallEvidence.Control

    private func active(_ window: [Control], whatsApp: Bool = true) -> Bool {
        ReadingCallEvidence.isActive(window: window, whatsApp: whatsApp)
    }

    private func call(group: Int? = nil) -> [Control] {
        [Control(["End voice call"], group: group), Control(["Mute"], group: group),
         Control(["Add participant"], group: group)]
    }

    func testLiveCuesAndFormattedButtonAliases() {
        let end = Control(["Close", "\u{200E}END\u{200F} VOICE‑CALL… [⌘⇧H]"])
        let mic = Control(["\u{2066}Unmute\u{2069} my mic (Ctrl + Shift + M)"])
        for cue in ["Add participant", "Add people…", "Add participants to call", "Share screen", "Switch to video call",
                    "Hold call", "Call connected", "Call duration: 00:42", "Call duration: 1:02:03"] {
            XCTAssertTrue(active([end, mic, Control(["Call info", cue])]), cue)
        }
        for mic in ["Mute", "Unmute [M]", "Mute/Unmute", "Mute call", "Unmute microphone ⌘M",
                    "Mute or unmute microphone", "Unmute yourself"] {
            XCTAssertTrue(active([end, Control([mic]), Control(["Add people"])]), mic)
        }
    }

    func testDiallingAndUnrelatedLabelsAreNotLiveCues() {
        let pair = [Control(["End voice call"]), Control(["Mute"])]
        XCTAssertFalse(active(pair))
        for label in ["00:42", "Call duration", "Call duration: 00:00", "Call duration: 00:79", "Connected devices",
                      "Add contact", "Share", "Start video", "Camera", "Call settings"] {
            XCTAssertFalse(active(pair + [Control([label])]), label)
        }
        XCTAssertFalse(active([Control(["End call"]), Control(["Mute notifications"]), Control(["Hold call"])]))
    }

    func testEachRoleNeedsItsOwnEnabledButton() {
        for index in call().indices {
            var buttons = call()
            buttons[index] = Control(buttons[index].aliases, enabled: false)
            XCTAssertFalse(active(buttons))
        }
        XCTAssertFalse(active([Control(["End call", "Mute microphone"]), Control(["Hold call"])]))
        XCTAssertFalse(active([Control(["End call"]), Control(["Mute", "Share screen"])]))
        XCTAssertFalse(active([Control(["End call", "Add people"]), Control(["Mute"])]))
        XCTAssertFalse(active([Control(["End call"]), Control(["Share screen"])]))
    }

    func testInactiveStatesVetoTheWholeWindowEvenWhenDisabled() {
        for label in ["Ri\u{200F}nging…", "Calling...", "Connecting", "Dialling", "Incoming voice call",
                      "Call status: Ringing", "Voice call is connecting", "No answer", "Cancel outgoing call",
                      "Answer (⌘A)", "Decline video call", "Accept", "Reject call", "Pre‑join",
                      "Join with video", "Waiting room", "Call has ended", "Voice call ended", "Call failed"] {
            let window = call(group: 1) + [Control(["More", label], group: 2, enabled: false)]
            XCTAssertFalse(active(window), label)
            XCTAssertFalse(active(window, whatsApp: false), label)
        }
    }

    func testOrdinaryButtonTextDoesNotVetoACall() {
        let unrelated = ["Calling settings", "Calling control", "Ringing tone", "Answer questions", "Decline invitation",
                         "Accept changes", "Reject edits", "Extended controls", "Connecting devices"]
        XCTAssertTrue(active(call() + unrelated.map { Control([$0]) }))
    }

    func testVoiceNoteNeedsAnUnambiguouslySeparateCompleteCallGroup() {
        for label in ["Record voice note", "Send a voice message", "Cancel audio message",
                      "Voice-to-text", "Stop dictation"] {
            let composer = Control([label], group: 2)
            XCTAssertTrue(active([composer] + call(group: 1)), label)
            XCTAssertFalse(active(call(group: 2) + [composer]), label)
            XCTAssertFalse(active(call() + [composer]), label)
            XCTAssertFalse(active(call(group: 1) + [Control([label])]), label)
        }
        var split = call(group: 1)
        split[2] = Control(["Add people"], group: 3)
        XCTAssertFalse(active(split + [Control(["Record voice message"], group: 2)]))
    }

    func testOtherAppsKeepTheTwoButtonRuleAndWindowsStayIndependent() {
        let end = Control(["End call"]), mute = Control(["Mute"]), hold = Control(["Hold call"])
        XCTAssertTrue(active([end, mute], whatsApp: false))
        XCTAssertFalse(active([Control(["Leave"]), mute], whatsApp: false))
        XCTAssertFalse(active([Control(["End call", "Mute"])], whatsApp: false))
        XCTAssertFalse(active([end, hold]))
        XCTAssertFalse(active([mute, hold]))
    }
}
