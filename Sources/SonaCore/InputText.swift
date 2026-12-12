import Foundation

/// A captured edit is in AX's UTF-16 coordinates. No clipboard fallback or
/// document-wide "select all" is needed to get a proofreading source.
public struct InputText {
    public let selection: NSRange
    public let textForProofreading: String?

    private let count: Int
    private let inspected: NSRange
    private let original: String

    public init?(selection: NSRange, count: Int, multiline: Bool, destination: Destination,
                 read: (NSRange) -> String?) {
        guard count >= 0, count < NSNotFound, selection.location >= 0, selection.location <= count,
              selection.length >= 0, selection.length <= count - selection.location,
              selection.length <= 8_192 else { return nil }
        self.selection = selection
        self.count = count

        if destination == .terminal {
            // Never sample scrollback. Only a caret, not a selection, can
            // receive single-line dictation in a terminal.
            guard selection.length == 0 else { return nil }
            inspected = selection
            original = ""
            textForProofreading = nil
            return
        }

        let shortField = count <= 4_096 && (!multiline || destination == .chat)
        if shortField {
            inspected = NSRange(location: 0, length: count)
        } else if selection.length > 0 {
            inspected = selection
        } else {
            // Validate a document caret using only its immediate surroundings.
            let before = min(32, selection.location)
            let after = min(32, count - selection.location)
            inspected = NSRange(location: selection.location - before, length: before + after)
        }

        let local = NSRange(location: selection.location - inspected.location, length: selection.length)
        guard let sample = inspected.length == 0 ? "" : read(inspected) else { return nil }
        let value = sample as NSString
        guard value.length == inspected.length else { return nil }
        for offset in [local.location, NSMaxRange(local)] where offset < value.length {
            guard value.rangeOfComposedCharacterSequence(at: offset).location == offset else { return nil }
        }
        original = sample

        let source: String?
        if selection.length > 0 {
            source = value.substring(with: local)
        } else {
            source = shortField && destination != .search ? sample : nil
        }
        textForProofreading = source?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? source : nil
    }

    public func editRange(replacing: Bool) -> NSRange? {
        guard replacing else { return selection }
        guard textForProofreading != nil else { return nil }
        return selection.length > 0 ? selection : inspected
    }

    /// `replacing` is true only after selecting the captured proofreading range.
    public func matches(selection: NSRange, count: Int, replacing: Bool,
                        read: (NSRange) -> String?) -> Bool {
        guard self.count == count, selection == editRange(replacing: replacing) else { return false }
        guard inspected.length > 0 else { return true }
        guard let current = read(inspected) else { return false }
        // Swift String equality normalizes canonically equivalent sequences; AX
        // ranges and edits must instead match the original code units exactly.
        return original.utf16.elementsEqual(current.utf16)
    }

    public static func canPaste(_ text: String, multiline: Bool, destination: Destination) -> Bool {
        guard text.utf16.count <= 131_072,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let paragraphs = multiline && destination == .prose
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 9, 10, 13, 0x2028, 0x2029:
                if !paragraphs { return false }
            case 0...31, 127...159: return false
            default:
                if destination == .terminal && scalar.properties.isBidiControl { return false }
            }
        }
        return true
    }

    /// Small Unicode packets keep extended graphemes intact. No Return,
    /// control sequence or key equivalent is expressible in this path.
    public static func terminalPackets(_ text: String) -> [[UInt16]]? {
        guard text.utf16.count <= 1_024, canPaste(text, multiline: false, destination: .terminal) else { return nil }
        var packets: [[UInt16]] = []
        var packet: [UInt16] = []
        for character in text {
            let units = String(character).utf16
            guard units.count <= 20 else { return nil }
            if packet.count + units.count > 20 {
                packets.append(packet)
                packet = []
            }
            packet.append(contentsOf: units)
        }
        packets.append(packet)
        return packets
    }
}
