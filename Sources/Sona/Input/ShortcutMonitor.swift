import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SonaCore

/// Main-thread only. Use one source at a time. Only the modifier tap runs
/// globally at idle; ordinary keys and placement clicks are separately gated.
final class ShortcutMonitor {
    enum Scope { case off, local, global }

    protocol Channel: AnyObject {
        var enabled: Bool { get set }
        var healthy: Bool { get }
    }

    struct Input {
        var tap: (ShortcutMonitor, [CGEventType], Bool) -> Channel? = { Tap($0, $1, enabled: $2) }
        var allowed: (_ local: Bool) -> Bool = ShortcutMonitor.allowed
        var activity: () -> InputGesture.Activity = { ShortcutMonitor.activity }
        var mouseDown: () -> Bool = { ShortcutMonitor.mouseDown }
        var held: () -> CGEventFlags = { CGEventSource.flagsState(.hidSystemState) }
    }

    private let input: Input
    private let disconnected: (_ timedOut: Bool) -> Void
    private let action: (ShortcutAction) -> Void
    private var gesture = InputGesture()
    private var modifiers: Channel?
    private var keys: Channel?
    private var clicks: Channel?
    private var local: Any?
    private var wakeup: DispatchWorkItem?
    private var generation = 0
    private var deliveredPrime = false

    init(input: Input = Input(), disconnected: @escaping (Bool) -> Void,
         action: @escaping (ShortcutAction) -> Void) {
        self.input = input
        self.disconnected = disconnected
        self.action = action
    }

    deinit {
        if let local { NSEvent.removeMonitor(local) }
    }

    var isActive: Bool {
        get { gesture.isActive }
        set {
            guard newValue != gesture.isActive else { return }
            publish(gesture.setActive(newValue))
        }
    }

    var awaitingClick: Bool {
        get { gesture.awaitingClick }
        set {
            guard newValue != gesture.awaitingClick else { return }
            gesture.awaitingClick = newValue
            synchronize()
        }
    }

    func connect(enabled: Bool, trusted: Bool) -> Scope {
        guard enabled else { stop(); return .off }
        if trusted, modifiers?.healthy == true, keys?.healthy == true {
            return .global
        }
        if modifiers != nil { stop() }
        if trusted, let flags = input.tap(self, [.flagsChanged], true),
           let keyboard = input.tap(self, [.keyDown, .keyUp], gesture.needsKeys) {
            if local != nil { stop() }
            modifiers = flags
            keys = keyboard
            synchronize()
            return .global
        }
        if local == nil {
            local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
                guard let self, self.local != nil else { return event }
                return self.receiveLocal(event)
            }
        }
        return local == nil ? .off : .local
    }

    // A failed placement tap must not disable voice shortcuts.
    func preparePlacement() -> Bool {
        guard modifiers?.healthy == true, keys?.healthy == true else { return false }
        if clicks?.healthy != true {
            clicks = input.tap(self, [.leftMouseDown, .leftMouseUp], awaitingClick)
        }
        return clicks?.healthy == true
    }

    func stop() {
        modifiers = nil
        keys = nil
        clicks = nil
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        resetPending()
    }

    func resetPending() {
        generation &+= 1
        _ = gesture.reset()
        synchronize()
        if deliveredPrime {
            deliveredPrime = false
            action(.discardPrime)
        }
    }

    func tapDisabled(timedOut: Bool) {
        // Invalidate queued commits immediately. Release the ports and tell
        // the model only after returning to the run loop.
        generation &+= 1
        wakeup?.cancel()
        DispatchQueue.main.async { [weak self, generation] in
            guard let self, self.generation == generation else { return }
            self.stop()
            self.disconnected(timedOut)
        }
    }

    func receiveLocal(_ event: NSEvent) -> NSEvent? {
        guard event.type == .flagsChanged || gesture.needsKeys else { return event }
        guard input.allowed(true) else { publish(gesture.reset()); return event }
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
        if event.type == .flagsChanged {
            modifierChanged(Int64(event.keyCode), flags, at: event.timestamp)
            return event
        }
        let swallow = keyChanged(down: event.type == .keyDown, escape: event.keyCode == kVK_Escape,
                                 flags: flags, repeated: event.isARepeat)
        return swallow ? nil : event
    }

    func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard input.allowed(false) else { publish(gesture.reset()); return false }
        switch type {
        case .flagsChanged:
            modifierChanged(event.getIntegerValueField(.keyboardEventKeycode), event.flags,
                            at: Double(event.timestamp) / 1e9)
        case .keyDown, .keyUp:
            guard gesture.needsKeys else { break }
            return keyChanged(down: type == .keyDown, escape: event.getIntegerValueField(.keyboardEventKeycode) == kVK_Escape,
                              flags: event.flags, repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        case .leftMouseDown, .leftMouseUp:
            guard awaitingClick else { break }
            let ordinary = Self.flags(event.flags).isEmpty && !Self.otherButtonDown
                && event.getIntegerValueField(.mouseEventClickState) == 1
            publish(gesture.leftButton(down: type == .leftMouseDown, ordinary: ordinary,
                                       at: Self.now, activity: input.activity()))

        default: break
        }
        return false
    }

    private func modifierChanged(_ code: Int64, _ flags: CGEventFlags, at time: TimeInterval) {
        let key = input.mouseDown() ? .other : Self.modifier(code)
        publish(gesture.flagsChanged(key, held: Self.flags(flags), at: time, activity: input.activity()))
    }

    private func keyChanged(down: Bool, escape: Bool, flags: CGEventFlags, repeated: Bool) -> Bool {
        guard escape else { publish(gesture.interrupt()); return false }
        let result = gesture.escape(down: down, plain: Self.flags(flags).isEmpty, repeated: repeated)
        publish(result.actions)
        return result.swallow
    }

    // Never perform app work (capture, AX, etc.) inside the event tap callback.
    private func publish(_ actions: [ShortcutAction]) {
        synchronize()
        guard !actions.isEmpty else { return }
        DispatchQueue.main.async { [weak self, generation] in
            guard let self else { return }
            for item in actions {
                guard self.generation == generation else { return }
                if item == .place && !self.awaitingClick { continue }
                if item != .discardPrime && item != .cancel && !self.input.allowed(self.local != nil) {
                    self.resetPending()
                    return
                }
                self.deliveredPrime = item == .prime
                self.action(item)
            }
        }
    }

    private func synchronize() {
        keys?.enabled = gesture.needsKeys
        clicks?.enabled = awaitingClick
        wakeup?.cancel()
        wakeup = nil
        guard let deadline = gesture.deadline else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.input.allowed(self.local != nil) else { self.resetPending(); return }
            if !Self.flags(self.input.held()).isEmpty || self.input.mouseDown() {
                self.publish(self.gesture.interrupt())
            } else {
                self.publish(self.gesture.expire(at: Self.now, activity: self.input.activity()))
            }
        }
        wakeup = task
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - Self.now), execute: task)
    }

    private static var now: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private static func allowed(local: Bool) -> Bool {
        guard !IsSecureEventInputEnabled() else { return false }
        guard NSApp?.isActive == true else { return !local }
        guard let window = NSApp.keyWindow else { return !local }
        let responder = window.firstResponder
        return !(responder is NSSecureTextField) && !((responder as? NSText)?.delegate is NSSecureTextField)
    }

    private static var mouseDown: Bool {
        CGEventSource.buttonState(.hidSystemState, button: .left) || otherButtonDown
    }

    private static var otherButtonDown: Bool {
        CGEventSource.buttonState(.hidSystemState, button: .right)
            || CGEventSource.buttonState(.hidSystemState, button: .center)
    }

    // Quartz counts modifier edges as flagsChanged, not keyDown/keyUp.
    // Keep both key counters: physical shortcuts may be consumed upstream.
    static var activity: InputGesture.Activity {
        activity { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
    }

    static func activity(counter: (CGEventType) -> UInt32) -> InputGesture.Activity {
        func count(_ types: [CGEventType]) -> UInt64 {
            types.reduce(0) { $0 + UInt64(counter($1)) }
        }
        return .init(other: count([.keyDown, .keyUp, .scrollWheel, .rightMouseDown, .rightMouseUp,
                                   .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                   .otherMouseDragged]),
                     leftButton: count([.leftMouseDown, .leftMouseUp]), motion: count([.mouseMoved]))
    }

    private static func flags(_ value: CGEventFlags) -> InputGesture.Flags {
        var result: InputGesture.Flags = []
        if value.contains(.maskControl) { result.insert(.control) }
        if value.contains(.maskAlternate) { result.insert(.option) }
        if !value.intersection([.maskShift, .maskCommand, .maskSecondaryFn, .maskHelp]).isEmpty {
            result.insert(.other)
        }
        return result
    }

    private static func modifier(_ code: Int64) -> InputGesture.Key {
        switch Int(code) {
        case kVK_Control: return .leftControl
        case kVK_RightControl: return .rightControl
        case kVK_Option: return .leftOption
        case kVK_RightOption: return .rightOption
        default: return .other
        }
    }

    private final class Tap: Channel {
        let port: CFMachPort
        let source: CFRunLoopSource
        var enabled: Bool {
            didSet {
                if enabled != oldValue { CGEvent.tapEnable(tap: port, enable: enabled) }
            }
        }

        var healthy: Bool {
            CFMachPortIsValid(port) && CFRunLoopSourceIsValid(source) && CGEvent.tapIsEnabled(tap: port) == enabled
        }

        init?(_ monitor: ShortcutMonitor, _ events: [CGEventType], enabled: Bool) {
            let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            let callback: CGEventTapCallBack = { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<ShortcutMonitor>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    owner.tapDisabled(timedOut: type == .tapDisabledByTimeout)
                    return nil
                }
                return owner.receive(type, event) ? nil : Unmanaged.passUnretained(event)
            }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                               options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                               userInfo: Unmanaged.passUnretained(monitor).toOpaque()),
                  let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
            self.port = port
            self.source = source
            self.enabled = enabled
            CGEvent.tapEnable(tap: port, enable: enabled)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            guard healthy else { return nil }
        }

        deinit {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(port)
        }
    }
}
