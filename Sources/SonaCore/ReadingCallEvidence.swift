import Foundation

public enum ReadingCallEvidence {
    /// One AX button and its title, description and help aliases in a single window.
    public struct Control: Sendable {
        public let aliases: [String]
        public let group: Int?
        public let enabled: Bool

        public init(_ aliases: [String], group: Int? = nil, enabled: Bool = true) {
            self.aliases = aliases
            self.group = group
            self.enabled = enabled
        }
    }

    private static let leave: Set<String> = [
        "leave call", "leave meeting", "leave the meeting", "leave huddle", "leave voice channel",
        "leave conference", "end call", "end meeting", "end meeting for all", "end huddle",
        "end video call", "end audio call", "end voice call", "end call for everyone",
        "hang up", "hangup", "disconnect from voice", "raccrocher", "colgar", "auflegen",
        "завершить звонок", "วางสาย", "挂断", "通話を終了"
    ]
    private static let microphone: Set<String> = [
        "mute microphone", "unmute microphone", "mute mic", "unmute mic",
        "mute my microphone", "unmute my microphone", "mute my mic", "unmute my mic",
        "mute your microphone", "unmute your microphone", "mute your mic", "unmute your mic",
        "mute myself", "unmute myself", "mute yourself", "unmute yourself", "mute call", "unmute call",
        "mute unmute microphone", "mute unmute mic", "mute or unmute microphone", "mute or unmute mic",
        "microphone muted", "microphone unmuted", "turn microphone on", "turn microphone off",
        "turn on microphone", "turn off microphone", "mute audio", "unmute audio",
        "mute my audio", "unmute my audio", "microphone on", "microphone off",
        "activer le micro", "couper le micro", "silenciar microfono", "activar microfono",
        "mikrofon einschalten", "mikrofon ausschalten", "выключить микрофон", "включить микрофон",
        "ปิดไมโครโฟน", "เปิดไมโครโฟน", "静音", "取消静音", "ミュート", "ミュート解除"
    ]
    private static let camera: Set<String> = [
        "turn on camera", "turn off camera", "turn camera on", "turn camera off",
        "camera on", "camera off", "start video", "stop video", "turn on video", "turn off video"
    ]
    private static let inCall: Set<String> = [
        "add participant", "add a participant", "add participants", "add people", "add people to call",
        "add participant to call", "add participants to call", "add to call", "invite to call",
        "share screen", "share your screen", "start screen sharing", "stop sharing screen", "stop screen sharing",
        "switch to video call", "switch to voice call", "hold call", "put call on hold", "resume call",
        "connected", "call connected", "call is connected", "voice call connected", "video call connected",
        "audio call connected"
    ]
    private static let duration = try! NSRegularExpression(pattern:
        #"^(?:(?:voice |audio |video )?call duration|(?:call )?connected(?: for)?)(?: *: *| )(?=.*[1-9])(?:[0-9]{1,2}:)?[0-5]?[0-9]:[0-5][0-9]$"#
    )
    // Bare state/action words must be the entire label (e.g. not "Calling settings").
    private static let inactive = try! NSRegularExpression(pattern:
        #"^(?:(?:call status:? )?(?:ringing|calling|diall?ing|(?:re)?connecting|ended|disconnected)|no answer|call again|"#
        + #"cancel call|cancel outgoing call|call back|answer|decline|accept|reject|answer decline|accept reject|answer with (?:audio|video))$"#
        + #"|^join(?:$| )"#
        + #"|\b(?:ask to join|request to join|before joining|waiting room|pre ?join|enter meeting|waiting for (?:the )?host|"#
        + #"(?:answer|decline|accept|reject|incoming|missed) (?:incoming |the )?(?:voice |audio |video )?call|"#
        + #"(?:call|meeting):? (?:(?:is )?(?:ringing|calling|diall?ing|(?:re)?connecting)|"#
        + #"(?:has )?ended|disconnected|failed|declined|rejected))\b"#
    )
    private static let voiceNote = try! NSRegularExpression(pattern:
        #"\b(?:voice (?:messages?|notes?|memos?|recordings?|to text|typing)|audio messages?|speech to text|dictation|dictate)\b"#
    )

    public static func isActive(controls: [[String]]) -> Bool {
        isActive(window: controls.map { Control($0) }, whatsApp: false)
    }

    /// Check every alias for vetoes, but count only distinct, enabled buttons as evidence.
    public static func isActive(window: [Control], whatsApp: Bool) -> Bool {
        var ends = Set<Int>()
        var genericEnds = Set<Int>()
        var media = Set<Int>()
        var genericMedia = Set<Int>()
        var cues = Set<Int>()
        var voiceGroups = Set<Int>()
        for (index, control) in window.enumerated() {
            for label in control.aliases where label.utf16.count <= 120 {
                let name = normalized(label)
                let range = NSRange(location: 0, length: name.utf16.count)
                if inactive.firstMatch(in: name, range: range) != nil { return false }
                if voiceNote.firstMatch(in: name, range: range) != nil {
                    guard let group = control.group else { return false }
                    voiceGroups.insert(group)
                }
                guard control.enabled else { continue }
                if leave.contains(name) { ends.insert(index) }
                if ["end", "leave", "disconnect"].contains(name) { genericEnds.insert(index) }
                if microphone.contains(name) || camera.contains(name) { media.insert(index) }
                if ["mute", "unmute", "mute unmute", "mute or unmute", "camera", "microphone", "share screen"].contains(name) {
                    genericMedia.insert(index)
                }
                if whatsApp, inCall.contains(name) || duration.firstMatch(in: name, range: range) != nil {
                    cues.insert(index)
                }
            }
        }

        if whatsApp && cues.isEmpty { return false }
        if !whatsApp && !voiceGroups.isEmpty { return false }
        let allMedia = media.union(genericMedia)
        for end in ends.union(genericEnds) {
            // A composer is harmless only if the whole call toolbar is known to be separate.
            let group = window[end].group
            if !voiceGroups.isEmpty {
                guard let group, !voiceGroups.contains(group) else { continue }
            }
            func eligible(_ index: Int) -> Bool {
                index != end && (voiceGroups.isEmpty || window[index].group == group)
            }
            for button in allMedia where eligible(button) {
                if whatsApp {
                    // Hang up and mute can also appear before an outgoing call connects.
                    if cues.contains(where: { $0 != button && eligible($0) }) { return true }
                } else if ends.contains(end) || media.contains(button) {
                    return true
                }
            }
        }
        return false
    }

    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let shortcut = try! NSRegularExpression(pattern:
        #"[⌘⇧⌥⌃]|\b(?:cmd|command|ctrl|control|shift|option|alt)\s*[+\p{Pd}]|(?:\([a-z0-9]\)|\[[a-z0-9]\])\s*$"#
    )

    private static func normalized(_ value: String) -> String {
        let label = String(value.unicodeScalars.filter { $0.properties.generalCategory != .format })
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
        let hint = shortcut.rangeOfFirstMatch(in: label, range: NSRange(location: 0, length: label.utf16.count))
        return label[..<(Range(hint, in: label)?.lowerBound ?? label.endIndex)]
            .split { $0.isWhitespace || ($0.isPunctuation && $0 != ":") || $0 == "+" }.joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters)
    }
}
