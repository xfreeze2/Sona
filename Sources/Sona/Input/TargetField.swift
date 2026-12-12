import ApplicationServices
import Foundation

/// Read metadata and rule out private, read-only and ambiguous controls before
/// making any request for actual text.
struct TargetField {
    struct Identity: Equatable {
        let role: String
        let subrole: String?
        let identifier: String?
        let description: String?
    }

    let identity: Identity
    let selection: NSRange
    let count: Int
    private let element: AXUIElement
    var multiline: Bool { identity.role == kAXTextAreaRole }

    static func focus(in app: AXUIElement) -> (element: AXUIElement, window: AXUIElement)? {
        guard let values = Attributes(app, [kAXFrontmostAttribute, kAXFocusedUIElementAttribute,
                                            kAXFocusedWindowAttribute]),
              values[kAXFrontmostAttribute] as? Bool == true,
              let element = values.element(kAXFocusedUIElementAttribute),
              let window = values.element(kAXFocusedWindowAttribute) else { return nil }
        return (element, window)
    }

    init?(_ element: AXUIElement, in window: AXUIElement, terminal: Bool = false) {
        let protection = ["AXProtectedContent", "AXProtected", "AXIsProtected", "AXSecure", "AXIsSecure", "AXReadOnly"]
        let editable = [kAXIsEditableAttribute, "AXEditable"]
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute, kAXRoleDescriptionAttribute,
                     kAXFocusedAttribute, kAXEnabledAttribute, kAXWindowAttribute, kAXNumberOfCharactersAttribute,
                     kAXSelectedTextRangeAttribute, kAXSelectedTextRangesAttribute] + protection + editable
        guard let values = Attributes(element, names),
              let role = values[kAXRoleAttribute] as? String, role == kAXTextFieldRole || role == kAXTextAreaRole,
              values[kAXEnabledAttribute] as? Bool == true, values[kAXFocusedAttribute] as? Bool == true,
              let owner = values.element(kAXWindowAttribute), CFEqual(owner, window),
              let count = values[kAXNumberOfCharactersAttribute] as? Int,
              let range = Self.range(values[kAXSelectedTextRangeAttribute]) else { return nil }

        // This allowlist also excludes AXSecureTextField and custom subroles.
        let subrole = values[kAXSubroleAttribute] as? String
        guard values[kAXSubroleAttribute] == nil || subrole == kAXSearchFieldSubrole,
              protection.allSatisfy({ values[$0] == nil || values[$0] as? Bool == false }),
              editable.allSatisfy({ values[$0] == nil || values[$0] as? Bool == true }) else { return nil }
        let identifier = values[kAXIdentifierAttribute] as? String
        let description = values[kAXRoleDescriptionAttribute] as? String
        let hints = [identifier, description].compactMap { $0?.lowercased() }.joined(separator: " ")
        guard !["secure", "password", "passcode", "one-time-code"].contains(where: hints.contains) else { return nil }
        if let raw = values[kAXSelectedTextRangesAttribute] {
            guard let ranges = raw as? [AnyObject], ranges.count == 1, Self.range(ranges.first) == range else {
                return nil
            }
        }
        guard (terminal && role == kAXTextAreaRole)
                || editable.contains(where: { values[$0] as? Bool == true })
                || Self.canSet(element, kAXValueAttribute)
                || Self.canSet(element, kAXSelectedTextAttribute) else { return nil }
        self.element = element
        self.identity = Identity(role: role, subrole: subrole, identifier: identifier, description: description)
        self.selection = range
        self.count = count
    }

    func read(_ range: NSRange) -> String? {
        var result: CFTypeRef?
        let status: AXError
        // Use the same source before and after expanding a draft's selection.
        if range.location == 0, range.length == count, count <= 4_096 {
            status = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &result)
        } else if range == selection {
            status = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &result)
        } else {
            guard let value = Self.axRange(range) else { return nil }
            status = AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, value, &result
            )
        }
        return status == .success ? result as? String : nil
    }

    func select(_ range: NSRange) -> Bool {
        guard let value = Self.axRange(range), Self.canSet(element, kAXSelectedTextRangeAttribute) else {
            return false
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    var canReplaceSelection: Bool { Self.canSet(element, kAXSelectedTextAttribute) }

    func replaceSelection(with text: String) -> Bool {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    private static func canSet(_ element: AXUIElement, _ name: String) -> Bool {
        var result: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }

    private static func axRange(_ range: NSRange) -> AXValue? {
        var value = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &value)
    }

    private static func range(_ raw: AnyObject?) -> NSRange? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = raw as! AXValue
        var range = CFRange()
        guard AXValueGetType(value) == .cfRange, AXValueGetValue(value, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
}

/// Batch AX calls to avoid one cross-process roundtrip per attribute. An absent
/// optional attribute is fine; transport failures never mean "not protected".
private struct Attributes {
    private var values: [String: AnyObject] = [:]
    subscript(_ key: String) -> AnyObject? { values[key] }

    init?(_ element: AXUIElement, _ names: [String]) {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result) == .success,
              let objects = result as? [AnyObject], objects.count == names.count else { return nil }
        for (name, object) in zip(names, objects) {
            if CFGetTypeID(object) == CFNullGetTypeID() { continue }
            if CFGetTypeID(object) == AXValueGetTypeID() {
                let value = object as! AXValue
                if AXValueGetType(value) == .axError {
                    var error = AXError.success
                    guard AXValueGetValue(value, .axError, &error),
                          error == .attributeUnsupported || error == .noValue else { return nil }
                    continue
                }
            }
            values[name] = object
        }
    }

    func element(_ key: String) -> AXUIElement? {
        guard let raw = values[key], CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
}
