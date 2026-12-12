import ApplicationServices
import Foundation
import SonaCore

/// One short-lived IPC budget per probe. Limit both the number of requests and
/// their wall time, including when the destination is unresponsive.
final class ReadingAX {
    private let deadline: DispatchTime
    private var remaining: Int

    init(milliseconds: Int, requests: Int) {
        deadline = .now() + .milliseconds(milliseconds)
        remaining = requests
    }

    var available: Bool {
        !Task.isCancelled && remaining > 0 && DispatchTime.now() < deadline
    }

    private func reserve(_ node: AXUIElement) -> Bool {
        guard available else { return false }
        remaining -= 1
        AXUIElementSetMessagingTimeout(node, 0.04)
        return true
    }

    func attributes(_ node: AXUIElement, _ names: [String]) -> [Any]? {
        guard reserve(node) else { return nil }
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(node, names as CFArray, [], &values) == .success,
              let array = values as? [Any], array.count == names.count else { return nil }
        return array
    }

    func elements(_ node: AXUIElement, _ attribute: String, limit: Int, tail: Bool = false) -> [AXUIElement]? {
        var start = 0
        if tail {
            var count = 0
            guard reserve(node),
                  AXUIElementGetAttributeValueCount(node, attribute as CFString, &count) == .success
            else { return nil }
            start = max(0, count - limit)
        }
        var values: CFArray?
        guard reserve(node),
              AXUIElementCopyAttributeValues(node, attribute as CFString, start, limit, &values) == .success,
              let array = values as? [Any] else { return nil }
        return array.compactMap(Self.element)
    }

    func children(_ node: AXUIElement, tail: Bool) -> [AXUIElement] {
        elements(node, kAXVisibleChildrenAttribute, limit: 24, tail: tail)
            ?? elements(node, kAXChildrenAttribute, limit: 24, tail: tail) ?? []
    }

    /// A call toolbar can sit before a long list of participants or after it.
    /// Keep the common, small container to a single request; the walk de-duplicates overlaps.
    func controlChildren(_ node: AXUIElement) -> [AXUIElement] {
        for key in [kAXVisibleChildrenAttribute, kAXChildrenAttribute] {
            guard let first = elements(node, key, limit: 24), !first.isEmpty else { continue }
            if first.count < 24 { return first }
            return first + (elements(node, key, limit: 12, tail: true) ?? [])
        }
        return []
    }

    func text(_ node: AXUIElement, in range: CFRange) -> String? {
        var range = range
        var value: CFTypeRef?
        guard range.location >= 0, (1...ReadingEvidence.textLimit).contains(range.length),
              let parameter = AXValueCreate(.cfRange, &range), reserve(node),
              AXUIElementCopyParameterizedAttributeValue(
                node, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value
              ) == .success, let text = value as? String, text.utf16.count <= range.length else { return nil }
        return text
    }

    static func belongs(_ node: AXUIElement, to pid: Int32) -> Bool {
        var owner: Int32 = 0
        return AXUIElementGetPid(node, &owner) == .success && owner == pid
    }

    // Unsupported attributes can be AX error objects, not values of the
    // requested type. Always check CF type IDs before using a bridged value.
    static func element(_ raw: Any) -> AXUIElement? {
        let object = raw as AnyObject
        guard CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return (object as! AXUIElement)
    }

    private static func value(_ raw: Any) -> AXValue? {
        let object = raw as AnyObject
        guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
        return (object as! AXValue)
    }

    static func range(_ raw: Any) -> CFRange? {
        var range = CFRange()
        guard let object = value(raw), AXValueGetValue(object, .cfRange, &range) else { return nil }
        return range
    }

    static func frame(_ position: Any, _ size: Any) -> CGRect? {
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard let p = value(position), let s = value(size),
              AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &extent),
              origin.x.isFinite, origin.y.isFinite, extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
