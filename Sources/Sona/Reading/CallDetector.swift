import ApplicationServices
import SonaCore

public enum CallDetector {
    @MainActor static func detect(pinned: CallCandidate?, backgroundWhatsApp: Bool = false) async -> CallCandidate? {
        guard !Task.isCancelled else { return nil }
        let apps = targets(pinned: pinned, primary: ReadingApplication.resolve(pinned?.pid),
                           background: pinned == nil && backgroundWhatsApp ? ReadingApplication.runningWhatsApp() : [])
        guard !apps.isEmpty else { return nil }
        let task = Task.detached(priority: .utility) { () -> ReadingApplication? in
            guard AXIsProcessTrusted() else { return nil }
            return apps.first { !Task.isCancelled && hasCall(in: $0) }
        }
        let match = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
        guard let match, !Task.isCancelled, ReadingApplication.resolve(match.pid) == match else { return nil }
        return match.callIdentity
    }

    static func targets(pinned: CallCandidate?, primary: ReadingApplication?,
                        background: [ReadingApplication]) -> [ReadingApplication] {
        if let pinned {
            guard let primary, primary.supportsCalls, primary.callIdentity == pinned else { return [] }
            return [primary]
        }
        var result: [ReadingApplication] = []
        if let primary, primary.supportsCalls { result.append(primary) }
        for app in background where app.isWhatsApp && !result.contains(where: { $0.pid == app.pid }) {
            result.append(app)
        }
        return result
    }

    private static func hasCall(in target: ReadingApplication) -> Bool {
        let ax = ReadingAX(milliseconds: 80, requests: 2)
        let app = AXUIElementCreateApplication(target.pid)
        var windows: [AXUIElement] = []
        if let focus = ax.attributes(app, [kAXFocusedWindowAttribute]),
           let window = ReadingAX.element(focus[0]) {
            windows.append(window)
        }
        for window in ax.elements(app, kAXWindowsAttribute, limit: 4) ?? [] where !windows.contains(window) {
            windows.append(window)
        }
        // A large chat in the focused window must not consume the call window's IPC budget.
        let count = min(windows.count, 4)
        for window in windows.prefix(count) {
            guard !Task.isCancelled, ReadingAX.belongs(window, to: target.pid) else { continue }
            let budget = ReadingAX(milliseconds: 300 / count, requests: 420 / count)
            let buttons = controls(in: window, limit: count == 1 ? 140 : 88,
                                   available: { budget.available }, metadata: { node in
                guard let info = budget.attributes(node, [kAXRoleAttribute, kAXHiddenAttribute, kAXEnabledAttribute]),
                      let role = info[0] as? String, info[1] as? Bool != true else { return nil }
                return (role, info[2] as? Bool != false)
            }, children: budget.controlChildren, aliases: { node in
                let keys = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueDescriptionAttribute]
                return budget.attributes(node, keys)?.compactMap { $0 as? String } ?? []
            })
            if ReadingCallEvidence.isActive(window: buttons, whatsApp: target.isWhatsApp) { return true }
        }
        return false
    }

    // Deliberately separate from screen reading: no window titles, static text,
    // selected text, text values, OCR, or microphone state in this traversal.
    static func controls<Node: Hashable>(
        in window: Node, limit: Int, available: () -> Bool,
        metadata: (Node) -> (role: String, enabled: Bool)?,
        children: (Node) -> [Node], aliases: (Node) -> [String]
    ) -> [ReadingCallEvidence.Control] {
        var pending: [(Node, Int, Int?, Int?)] = [(window, 0, nil, nil)]
        var seen: Set<Node> = [window]
        var buttons: [ReadingCallEvidence.Control] = []
        var index = 0
        while index < pending.count, available() {
            let (node, depth, group, toolbar) = pending[index]
            index += 1
            guard let info = metadata(node) else { continue }
            switch info.role {
            case "AXButton", "AXCheckBox", "AXToggleButton", "AXMenuButton", "AXPopUpButton", "AXSwitch":
                let names = aliases(node)
                if !names.isEmpty { buttons.append(.init(names, group: group, enabled: info.enabled)) }
            case "AXWindow", "AXGroup", "AXToolbar", "AXSplitGroup", "AXScrollArea", "AXWebArea",
                 "AXTabGroup", "AXSheet", "AXDialog", "AXPopover", "AXUnknown", "AXLayoutArea",
                 "AXOpaqueProviderGroup", "AXList":
                guard depth < 14, pending.count < limit else { continue }
                let bar = info.role == "AXToolbar" ? index : toolbar
                let parent = bar ?? (info.role == "AXGroup" || info.role == "AXSheet" ? index : group)
                for child in children(node) where seen.insert(child).inserted {
                    pending.append((child, depth + 1, parent, bar))
                    if pending.count == limit { break }
                }
            default:
                continue
            }
        }
        return buttons
    }
}
