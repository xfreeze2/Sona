import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SonaCore

/// A single-use, main-thread reference to a specific external editor. Never
/// activate an application, move focus, or look for a substitute destination.
final class TextTarget {
    let origin: String
    let pid: Int32
    let destination: Destination
    var textForProofreading: String? { text.textForProofreading }

    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm", "dev.warp.warp-stable"
    ]

    private let app: NSRunningApplication
    private let application: AXUIElement
    private let window: AXUIElement
    private let element: AXUIElement
    private let field: TargetField
    private let text: InputText
    private var used = false
    private var replyActivity: InputGesture.Activity?

    static func capture(emptyChatOnly: Bool = false) -> TextTarget? {
        guard accessible, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        if emptyChatOnly, !ReadingApplication.isChat(app.bundleIdentifier?.lowercased() ?? "") { return nil }
        return TextTarget(app, emptyChatOnly: emptyChatOnly)
    }

    static var frontmostDestination: Destination {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return classify(bundle: id, field: nil)
    }

    private init?(_ app: NSRunningApplication, emptyChatOnly: Bool) {
        if emptyChatOnly { replyActivity = ShortcutMonitor.activity }
        let pid = app.processIdentifier
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier, app.isActive, !app.isTerminated,
              let bundle = app.bundleIdentifier, !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier,
              let name = app.localizedName, !name.isEmpty, name.lowercased() != "sona" else { return nil }

        let application = AXUIElementCreateApplication(pid)
        var owner: pid_t = 0
        guard AXUIElementSetMessagingTimeout(application, 0.045) == .success,
              let focus = TargetField.focus(in: application),
              AXUIElementGetPid(focus.element, &owner) == .success, owner == pid,
              AXUIElementGetPid(focus.window, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(focus.element, 0.045) == .success,
              let field = TargetField(focus.element, in: focus.window,
                                      terminal: Self.terminals.contains(bundle.lowercased())) else { return nil }
        let destination = Self.classify(bundle: bundle, field: field)
        if emptyChatOnly, destination != .chat || field.count != 0 { return nil }
        guard let text = InputText(selection: field.selection, count: field.count, multiline: field.multiline,
                                  destination: destination, read: field.read) else { return nil }
        self.app = app
        self.origin = name
        self.pid = pid
        self.application = application
        self.window = focus.window
        self.element = focus.element
        self.field = field
        self.destination = destination
        self.text = text
        guard sameFocus() else { return nil }
    }

    /// Chat apps can reuse a single AX composer across conversations. Count
    /// only clicks on Reply and Finish as expected input; never rebind focus.
    func accountForLensClick() {
        guard let replyActivity else { return }
        let now = ShortcutMonitor.activity
        if now.unchanged(since: replyActivity, allowingLensClick: true) { self.replyActivity = now }
    }

    /// Use the editor's selection API without reading the pasteboard. For
    /// proofreading prefer one native Paste undo group when the OS allows it.
    func insert(_ text: String, replacing: Bool) -> Bool {
        guard Self.accessible, !used, Self.unmodified,
              InputText.canPaste(text, multiline: field.multiline, destination: destination),
              let range = self.text.editRange(replacing: replacing) else { return false }

        let start = Self.inputStamp
        guard matches(replacing: false) else { return false }
        if destination == .terminal {
            guard !replacing, Self.terminals.contains(app.bundleIdentifier?.lowercased() ?? "") else { return false }
            used = insertTerminalText(text, stamp: start)
            return used
        }
        let writable = field.canReplaceSelection
        let paste = replacing || !writable ? HostPaste(text) : nil
        guard writable || paste != nil else { return false }

        // For proofreading an entire draft select only its verified UTF-16
        // range. Never send Cmd-A or replace AXValue (which bypasses host undo).
        let expanded = range != self.text.selection
        guard !expanded || matches(replacing: false), Self.unmodified, Self.inputStamp == start else { return false }
        guard !expanded || field.select(range) else { return false }
        func valid() -> Bool {
            matches(replacing: replacing) && Self.unmodified && Self.inputStamp == start
        }
        // Never retry an ambiguous edit: a timed-out host may already have inserted it.
        let posted = paste?.post(to: pid, validate: valid) ?? (valid() && field.replaceSelection(with: text))
        if !posted, expanded, matches(replacing: true), Self.inputStamp == start {
            _ = field.select(self.text.selection)
        }
        used = posted
        return posted
    }

    private func insertTerminalText(_ text: String, stamp: UInt64) -> Bool {
        guard let packets = InputText.terminalPackets(text),
              let source = CGEventSource(stateID: .combinedSessionState) else { return false }
        var events: [CGEvent] = []
        for units in packets {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Space),
                                          keyDown: down) else { return false }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                events.append(event)
            }
        }
        guard matches(replacing: false), Self.unmodified, Self.inputStamp == stamp else { return false }
        for event in events { event.postToPid(pid) }
        return true
    }

    private func sameFocus() -> Bool {
        if let replyActivity, !ShortcutMonitor.activity.unchanged(since: replyActivity) { return false }
        guard Self.accessible, app.isActive, !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let focus = TargetField.focus(in: application) else { return false }
        return CFEqual(focus.window, window) && CFEqual(focus.element, element)
    }

    private func matches(replacing: Bool) -> Bool {
        guard sameFocus(), let live = TargetField(element, in: window, terminal: destination == .terminal),
              live.identity == field.identity,
              text.matches(selection: live.selection, count: live.count, replacing: replacing, read: live.read)
        else { return false }
        return sameFocus()
    }

    private static var accessible: Bool {
        Thread.isMainThread && AXIsProcessTrusted() && !IsSecureEventInputEnabled()
    }

    private static var unmodified: Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
            && !CGEventSource.buttonState(.combinedSessionState, button: .left)
            && !CGEventSource.buttonState(.combinedSessionState, button: .right)
    }

    private static var inputStamp: UInt64 {
        let events: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                     .otherMouseDown, .scrollWheel]
        return events.reduce(0) { $0 + UInt64(CGEventSource.counterForEventType(.hidSystemState, eventType: $1)) }
    }

    private static func classify(bundle: String, field: TargetField?) -> Destination {
        let id = bundle.lowercased()
        let hint = [field?.identity.identifier, field?.identity.description].compactMap { $0 }.joined().lowercased()
        if field?.identity.subrole == kAXSearchFieldSubrole || hint.contains("search") { return .search }
        if hint.contains("terminal") || hint.contains("xterm")
            || terminals.contains(id) {
            return .terminal
        }
        return ReadingApplication.isChat(id) ? .chat : .prose
    }
}
