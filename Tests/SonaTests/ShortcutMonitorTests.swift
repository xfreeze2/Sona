import AppKit
import Carbon.HIToolbox
import SonaCore
import XCTest
@testable import Sona

/// Feed events directly into the two adapters. Nothing is posted, no global
/// taps are installed, and no physical keyboard state is read.
final class ShortcutMonitorTests: XCTestCase {
    private var input: ShortcutMonitor.Input {
        .init(tap: { _, _, _ in XCTFail("Unexpected tap request"); return nil },
              allowed: { _ in true }, activity: { .init() }, mouseDown: { false }, held: { [] })
    }

    @MainActor private func send(_ monitor: ShortcutMonitor, _ key: Int, _ flags: CGEventFlags,
                                 at time: Double, type: CGEventType = .flagsChanged,
                                 local: Bool = false) throws -> Bool {
        if local {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: NSEvent.EventType(rawValue: UInt(type.rawValue))!,
                location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags.rawValue)),
                timestamp: time, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(key)))
            return monitor.receiveLocal(event) == nil
        }
        let event = try XCTUnwrap(CGEvent(source: nil))
        event.type = type
        event.timestamp = UInt64(time * 1e9)
        event.flags = flags
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(key))
        return monitor.receive(type, event)
    }

    @MainActor private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor func testConnectionFollowsOptInAndRealPortHealthIndependentlyOfPlacement() async throws {
        final class Port: ShortcutMonitor.Channel {
            var healthy = true
            var enabled = false
        }
        var state = input
        var denied: CGEventType = .keyDown
        var ports: [CGEventType: Port] = [:]
        state.tap = { _, events, enabled in
            guard !events.contains(denied) else { return nil }
            let port = Port()
            port.enabled = enabled
            ports[events[0]] = port
            return port
        }
        let monitor = ShortcutMonitor(input: state, disconnected: { _ in XCTFail() }) { _ in XCTFail() }
        XCTAssertEqual(monitor.connect(enabled: false, trusted: true), .off)
        XCTAssertEqual(monitor.connect(enabled: true, trusted: false), .local)
        XCTAssertTrue(ports.isEmpty)
        XCTAssertEqual(monitor.connect(enabled: true, trusted: true), .local)
        denied = .leftMouseDown
        XCTAssertEqual(monitor.connect(enabled: true, trusted: true), .global)
        let flags = try XCTUnwrap(ports[.flagsChanged])
        let keys = try XCTUnwrap(ports[.keyDown])
        XCTAssertTrue(flags.enabled)
        XCTAssertFalse(keys.enabled)
        XCTAssertFalse(try send(monitor, kVK_Control, .maskControl, at: 1))
        XCTAssertTrue(keys.enabled)
        XCTAssertFalse(try send(monitor, kVK_LeftArrow, .maskControl, at: 1.03, type: .keyDown))
        XCTAssertFalse(keys.enabled)
        XCTAssertFalse(monitor.preparePlacement())
        XCTAssertEqual(monitor.connect(enabled: true, trusted: true), .global)
        XCTAssertTrue(ports[.flagsChanged] === flags)
        flags.healthy = false
        XCTAssertEqual(monitor.connect(enabled: true, trusted: true), .global)
        XCTAssertFalse(ports[.flagsChanged] === flags)
        XCTAssertEqual(monitor.connect(enabled: true, trusted: false), .local)
        XCTAssertFalse(monitor.preparePlacement())
        XCTAssertEqual(monitor.connect(enabled: false, trusted: false), .off)
    }

    @MainActor func testVoiceRoutingHonorsScopeConsentAndCurrentSession() async {
        let model = SonaModel(review: true)
        XCTAssertNil(model.voiceShortcut(.tap, inSona: true))
        model.controlScope = .local
        XCTAssertEqual(model.voiceShortcut(.tap, inSona: true), .needsAccess("Microphone"))
        model.access.microphone = true
        XCTAssertEqual(model.voiceShortcut(.doubleTap, inSona: true), .needsAccess("Speech Recognition"))
        model.access.speech = true
        XCTAssertEqual(model.voiceShortcut(.tap, inSona: true), .start(.idea))
        XCTAssertNil(model.voiceShortcut(.tap, inSona: false))
        XCTAssertNil(model.voiceShortcut(.doubleTap, inSona: false))
        model.controlScope = .global
        XCTAssertEqual(model.voiceShortcut(.tap, inSona: false), .start(.dictate))
        XCTAssertEqual(model.voiceShortcut(.doubleTap, inSona: false), .start(.captions))
        XCTAssertNil(model.voiceShortcut(.hold, inSona: true))
        model.session.begin(.listening(.dictate))
        XCTAssertEqual(model.voiceShortcut(.tap, inSona: false), .finish)
        XCTAssertNil(model.voiceShortcut(.doubleTap, inSona: true))
        model.session.begin(.working("Finishing…"))
        XCTAssertNil(model.voiceShortcut(.tap, inSona: false))
    }

    @MainActor func testDoubleTapHoldAndTranslationThroughQuartzAdapter() async throws {
        var actions: [ShortcutAction] = []
        let monitor = ShortcutMonitor(input: input, disconnected: { _ in XCTFail() }) { actions.append($0) }
        let events: [(Int, CGEventFlags, Double)] = [
            (kVK_Control, .maskControl, 1), (kVK_Control, [], 1.03),
            (kVK_RightControl, .maskControl, 1.1), (kVK_RightControl, [], 1.14),
            (kVK_Control, .maskControl, 2), (kVK_Control, [], 2.6),
            (kVK_RightOption, .maskAlternate, 3), (kVK_Control, [.maskControl, .maskAlternate], 3.02),
            (kVK_RightOption, .maskControl, 3.1), (kVK_Control, [], 3.12)
        ]
        for (key, flags, time) in events { XCTAssertFalse(try send(monitor, key, flags, at: time)) }
        await drain()
        XCTAssertEqual(actions, [.prime, .discardPrime, .doubleTap, .hold, .translate])
    }

    @MainActor func testBothControlKeysReachTheSilentLensThroughTheRealTimer() async throws {
        for (local, key) in [(true, kVK_Control), (false, kVK_RightControl)] {
            let model = SonaModel(review: true)
            model.page = .stream
            model.prefs.shortcuts = true
            model.controlScope = local ? .local : .global
            model.testControl()
            XCTAssertEqual(model.phase, .controlTest(received: false))
            XCTAssertFalse(model.phase.canStart)
            XCTAssertFalse(model.phase.ownsEscape)
            let received = expectation(description: "Control released and disambiguated")
            var actions: [ShortcutAction] = []
            let monitor = ShortcutMonitor(input: input, disconnected: { _ in XCTFail() }) {
                actions.append($0)
                model.handle($0)
                if $0 == .tap { received.fulfill() }
            }
            if local {
                XCTAssertEqual(monitor.connect(enabled: true, trusted: false), .local)
                XCTAssertEqual(monitor.connect(enabled: true, trusted: false), .local)
            }
            let now = ProcessInfo.processInfo.systemUptime
            XCTAssertFalse(try send(monitor, key, [.maskControl, .maskAlphaShift], at: now - 0.05, local: local))
            XCTAssertFalse(try send(monitor, key, .maskAlphaShift, at: now, local: local))
            await fulfillment(of: [received], timeout: 2)
            XCTAssertEqual(actions, [.prime, .tap])
            XCTAssertEqual(model.phase, .controlTest(received: true))
            XCTAssertTrue(model.phase.showsLens)
            XCTAssertGreaterThan(model.phase.lensSize.width, 0)
            for other in [ShortcutAction.doubleTap, .hold, .translate, .place] { model.handle(other) }
            XCTAssertEqual(model.phase, .controlTest(received: true))
            XCTAssertFalse(model.primed)
            XCTAssertNil(model.operation)
            XCTAssertTrue(model.items.isEmpty)
            model.cancel()
            XCTAssertEqual(model.phase, .idle)
            XCTAssertEqual(monitor.connect(enabled: false, trusted: true), .off)
        }
    }

    @MainActor func testChordsVetoBothAdaptersEvenWithUnchangedHIDCounters() async throws {
        for local in [true, false] {
            var actions: [ShortcutAction] = []
            let monitor = ShortcutMonitor(input: input, disconnected: { _ in XCTFail() }) { actions.append($0) }
            for key in [kVK_Space, kVK_LeftArrow, kVK_Escape] {
                XCTAssertFalse(try send(monitor, kVK_Control, .maskControl, at: 1, local: local))
                XCTAssertFalse(try send(monitor, key, .maskControl, at: 1.01, type: .keyDown, local: local))
                XCTAssertFalse(try send(monitor, kVK_Control, [], at: 1.04, local: local))
                XCTAssertFalse(try send(monitor, key, [], at: 1.07, type: .keyUp, local: local))
            }
            XCTAssertFalse(try send(monitor, kVK_Option, .maskAlternate, at: 2, local: local))
            let chord: CGEventFlags = [.maskControl, .maskAlternate]
            XCTAssertFalse(try send(monitor, kVK_RightControl, chord, at: 2.04, local: local))
            XCTAssertFalse(try send(monitor, kVK_Space, chord, at: 2.07, type: .keyDown, local: local))
            XCTAssertFalse(try send(monitor, kVK_Option, .maskControl, at: 2.1, local: local))
            XCTAssertFalse(try send(monitor, kVK_RightControl, [], at: 2.2, local: local))
            await drain()
            XCTAssertEqual(actions, [])
        }
    }

    @MainActor func testHIDCountersDistinguishModifierEdgesFromInterceptedKeys() async throws {
        var counts: [CGEventType: UInt32] = [.keyDown: 87, .keyUp: 96]
        var state = input
        state.activity = { ShortcutMonitor.activity { counts[$0, default: 0] } }
        var actions: [ShortcutAction] = []
        let monitor = ShortcutMonitor(input: state, disconnected: { _ in XCTFail() }) { actions.append($0) }
        monitor.isActive = true
        for intervening in [CGEventType.flagsChanged, .keyDown, .keyUp, .scrollWheel, .mouseMoved, .leftMouseDown] {
            counts[.flagsChanged, default: 0] += 1
            XCTAssertFalse(try send(monitor, kVK_RightControl, .maskControl, at: 1))
            counts[intervening, default: 0] += 1
            XCTAssertFalse(try send(monitor, kVK_RightControl, [], at: 1.06))
            await drain()
            XCTAssertEqual(actions, intervening == .flagsChanged ? [.tap] : [])
            actions.removeAll()
        }
    }

    @MainActor func testOnlyPlainEscapeDuringAnInteractionOwnsItsRelease() async throws {
        var actions: [ShortcutAction] = []
        let monitor = ShortcutMonitor(input: input, disconnected: { _ in XCTFail() }) { actions.append($0) }
        XCTAssertFalse(try send(monitor, kVK_Escape, [], at: 1, type: .keyDown))
        monitor.isActive = true
        XCTAssertFalse(try send(monitor, kVK_Escape, .maskCommand, at: 2, type: .keyDown))
        XCTAssertFalse(try send(monitor, kVK_Escape, [], at: 2.1, type: .keyUp))
        XCTAssertTrue(try send(monitor, kVK_Escape, [], at: 3, type: .keyDown))
        monitor.isActive = false
        XCTAssertTrue(try send(monitor, kVK_Escape, [], at: 3.1, type: .keyUp))
        XCTAssertFalse(try send(monitor, kVK_Escape, [], at: 4, type: .keyDown))
        await drain()
        XCTAssertEqual(actions, [.cancel])
    }

    @MainActor func testSecureInputAndLossOfLocalFocusCancelPendingWork() async throws {
        var allowed = false
        var state = input
        state.allowed = { local in local && allowed }
        var actions: [ShortcutAction] = []
        let monitor = ShortcutMonitor(input: state, disconnected: { _ in XCTFail() }) { actions.append($0) }
        XCTAssertEqual(monitor.connect(enabled: true, trusted: false), .local)
        for permitted in [false, true] {
            allowed = permitted
            let now = ProcessInfo.processInfo.systemUptime
            XCTAssertFalse(try send(monitor, kVK_Control, .maskControl, at: now - 0.05, local: true))
            XCTAssertFalse(try send(monitor, kVK_Control, [], at: now, local: true))
            await drain()
            XCTAssertEqual(actions, permitted ? [.prime] : [])
        }
        allowed = false
        monitor.resetPending()
        monitor.isActive = true
        XCTAssertFalse(try send(monitor, kVK_Escape, [], at: 1, type: .keyDown, local: true))
        await drain()
        XCTAssertEqual(actions, [.prime, .discardPrime])
        monitor.stop()
    }

    @MainActor func testDisabledTapsReportLossAndNeverDispatchStaleCommits() async throws {
        for timeout in [true, false] {
            var actions: [ShortcutAction] = []
            var losses: [Bool] = []
            let monitor = ShortcutMonitor(input: input, disconnected: { losses.append($0) }) { actions.append($0) }
            let now = ProcessInfo.processInfo.systemUptime
            XCTAssertFalse(try send(monitor, kVK_Control, .maskControl, at: now - 0.05))
            XCTAssertFalse(try send(monitor, kVK_Control, [], at: now))
            await drain()
            monitor.tapDisabled(timedOut: timeout)
            await drain()
            XCTAssertEqual(losses, [timeout])
            XCTAssertEqual(actions, [.prime, .discardPrime])
            monitor.isActive = true
            XCTAssertFalse(try send(monitor, kVK_Control, .maskControl, at: 2))
            XCTAssertFalse(try send(monitor, kVK_Control, [], at: 2.03))
            monitor.tapDisabled(timedOut: true)
            monitor.stop()
            await drain()
            XCTAssertEqual(losses, [timeout])
            XCTAssertEqual(actions, [.prime, .discardPrime])
        }
    }
}
