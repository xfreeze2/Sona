import AppKit
import Carbon.HIToolbox

/// One ordinary host edit. Save every representation before taking ownership;
/// never restore over another copy, even if it contains identical text.
struct HostPaste {
    private static let marker = NSPasteboard.PasteboardType("app.sona.temporary-paste")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private let token = Data(UUID().uuidString.utf8)
    private let board: NSPasteboard
    private let previousChange: Int
    private let previousItems: [NSPasteboardItem]
    private let temporary: NSPasteboardItem
    private let down: CGEvent
    private let up: CGEvent

    init?(_ text: String) {
        let key = CGKeyCode(kVK_ANSI_V)
        guard Self.isCommandV(key) else { return nil }
        let board = NSPasteboard.general
        // Don't trigger a pasteboard privacy dialog from an automatic edit.
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow { return nil }
        let change = board.changeCount
        guard let items = board.pasteboardItems, items.count <= 16,
              items.allSatisfy(Self.canPreserve) else { return nil }
        var budget = 4 * 1_024 * 1_024
        var previous: [NSPasteboardItem] = []
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= budget,
                      copy.setData(data, forType: type) else { return nil }
                budget -= data.count
            }
            previous.append(copy)
        }

        let temporary = NSPasteboardItem()
        guard board.changeCount == change,
              temporary.setString(text, forType: .string),
              temporary.setData(token, forType: Self.marker),
              temporary.setData(Data(), forType: Self.transient),
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return nil }
        down.flags = .maskCommand
        up.flags = .maskCommand
        self.board = board
        self.previousChange = change
        self.previousItems = previous
        self.temporary = temporary
        self.down = down
        self.up = up
    }

    // Check just the synthetic shortcut against the layout. A physical ANSI V
    // can mean a completely different command on a non-QWERTY keyboard.
    private static func isCommandV(_ key: CGKeyCode) -> Bool {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return false }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard CFDataGetLength(data) >= MemoryLayout<UCKeyboardLayout>.size,
              let bytes = CFDataGetBytePtr(data) else { return false }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var state: UInt32 = 0
        var length = 0
        var character: UniChar = 0
        let status = withExtendedLifetime((source, data)) {
            UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                           UInt32(kUCKeyTranslateNoDeadKeysMask), &state, 1, &length, &character)
        }
        return status == noErr && length == 1 && (character == 0x76 || character == 0x56)
    }

    private static func canPreserve(_ item: NSPasteboardItem) -> Bool {
        guard (1...32).contains(item.types.count) else { return false }
        return item.types.allSatisfy { type in
            let name = type.rawValue.lowercased()
            return type != marker && type != transient && type != .tiff && type != .png && type != .pdf
                && !name.contains("concealed") && !name.contains("password")
                && !name.contains("credential") && !name.contains("promise")
        }
    }

    func post(to pid: Int32, validate: () -> Bool) -> Bool {
        guard board.changeCount == previousChange else { return false }
        let blank = board.prepareForNewContents(with: .currentHostOnly)
        guard board.changeCount == blank, board.writeObjects([temporary]) else {
            if board.changeCount == blank { restore() }
            return false
        }
        let change = board.changeCount
        guard validate(), stillOwn(change) else {
            if stillOwn(change) { restore() }
            return false
        }

        // Process-directed delivery never retargets the edit to another app.
        down.postToPid(pid)
        up.postToPid(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            if stillOwn(change) { restore() }
        }
        return true
    }

    private func stillOwn(_ change: Int) -> Bool {
        board.changeCount == change && board.data(forType: Self.marker) == token && board.changeCount == change
    }

    private func restore() {
        let blank = board.prepareForNewContents(with: .currentHostOnly)
        if !previousItems.isEmpty, board.changeCount == blank {
            board.writeObjects(previousItems)
        }
    }
}
