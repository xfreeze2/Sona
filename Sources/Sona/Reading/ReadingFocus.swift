import ApplicationServices
import Carbon.HIToolbox
import Foundation
import SonaCore

struct ReadingRole {
    let name: String
    let subrole: String
    let secure: Bool

    static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent", kAXHiddenAttribute]

    init?(_ values: [Any]) {
        guard let role = values[0] as? String, values[3] as? Bool != true else { return nil }
        name = role
        subrole = values[1] as? String ?? ""
        secure = values[2] as? Bool == true || role == "AXSecureTextField"
            || subrole == kAXSecureTextFieldSubrole || subrole.contains("Password")
    }

    var isChrome: Bool {
        if subrole == kAXSearchFieldSubrole || subrole.contains("Sidebar") ||
            subrole.contains("Navigation") || subrole.contains("Search") { return true }
        if ["AXLandmarkBanner", "AXLandmarkComplementary", "AXLandmarkContentInfo"].contains(subrole) {
            return true
        }
        switch name {
        case "AXToolbar", "AXMenu", "AXMenuBar", "AXMenuItem", "AXMenuBarItem", "AXTab",
             "AXScrollBar", "AXStatusBar", "AXSidebar", "AXSearchField", "AXAddressField": return true
        default: return false
        }
    }
}

/// Retain only for the duration of a single gesture. Re-check the AX window,
/// focused element and selection as well as the PID after any expensive work.
struct ReadingFocus: Equatable {
    let app: ReadingApplication
    let window: AXUIElement
    let frame: CGRect
    private let title: String?
    private let field: AXUIElement?
    let selection: String

    var surface: ReadingSurface { app.surface(windowTitle: title) }

    static func current(_ app: ReadingApplication) -> Self? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        let ax = ReadingAX(milliseconds: 170, requests: 26)
        let root = AXUIElementCreateApplication(app.pid)
        guard let state = ax.attributes(root, [kAXFrontmostAttribute, kAXFocusedWindowAttribute,
                                               kAXFocusedUIElementAttribute]),
              state[0] as? Bool == true, let window = ReadingAX.element(state[1]),
              ReadingAX.belongs(window, to: app.pid),
              let info = ax.attributes(window, [kAXPositionAttribute, kAXSizeAttribute,
                                                 kAXTitleAttribute, kAXMinimizedAttribute]),
              info[3] as? Bool != true, let frame = ReadingAX.frame(info[0], info[1]) else { return nil }
        let field = ReadingAX.element(state[2])
        guard let selection = selection(in: field, window: window, ax: ax) else { return nil }
        return Self(app: app, window: window, frame: frame, title: info[2] as? String,
                    field: field, selection: selection)
    }

    // nil means unsafe or indeterminate, "" means no selection. An explicit
    // but unsuitable selection must never silently translate a different pane.
    private static func selection(in field: AXUIElement?, window: AXUIElement, ax: ReadingAX) -> String? {
        var candidates: [AXUIElement] = []
        var cursor = field
        var depth = 0
        while let node = cursor, node != window {
            guard depth < 16,
                  let info = ax.attributes(node, ReadingRole.attributes + [kAXParentAttribute, kAXWindowAttribute]),
                  let role = ReadingRole(info), !role.secure, !role.isChrome else { return nil }
            if let owner = ReadingAX.element(info[5]), owner != window { return nil }
            if depth == 0 || role.name == "AXWebArea" || role.name == "AXTextArea" {
                candidates.append(node)
            }
            cursor = ReadingAX.element(info[4])
            depth += 1
        }
        for candidate in candidates {
            guard let ranges = ax.attributes(candidate, [kAXSelectedTextRangeAttribute]) else { return nil }
            let range = ReadingAX.range(ranges[0])
            if let range, range.length > ReadingEvidence.textLimit { return nil }
            guard let values = ax.attributes(candidate, [kAXSelectedTextAttribute]) else { return nil }
            if let text = values[0] as? String, !text.isEmpty {
                return text.utf16.count <= ReadingEvidence.textLimit ? text : nil
            }
            if let range, range.length > 0 {
                guard let text = ax.text(candidate, in: range), !text.isEmpty else { return nil }
                return text
            }
        }
        return ""
    }
}
