import AppKit
import SonaCore

/// Only the workspace lookup touches the main actor. Never fall back from a
/// requested participant PID to a different, newly frontmost application.
struct ReadingApplication: Equatable, Sendable {
    let pid: Int32
    let name: String
    private let bundle: String
    private let launched: Date?

    init(pid: Int32, name: String, bundle: String, launched: Date?) {
        self.pid = pid
        self.name = name
        self.bundle = bundle.lowercased()
        self.launched = launched
    }

    @MainActor static func resolve(_ pid: Int32? = nil) -> Self? {
        let running: NSRunningApplication?
        if let pid {
            guard pid > 0 else { return nil }
            running = NSRunningApplication(processIdentifier: pid)
        } else {
            running = NSWorkspace.shared.frontmostApplication
        }
        guard let app = running, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular, let name = app.localizedName else { return nil }
        return Self(pid: app.processIdentifier, name: name, bundle: app.bundleIdentifier ?? "", launched: app.launchDate)
    }

    private static let whatsAppBundles = ["net.whatsapp.WhatsApp", "net.whatsapp.WhatsApp.beta", "net.whatsapp.WhatsAppSMB"]
    private static let whatsAppIDs = Set(whatsAppBundles.map { $0.lowercased() })
    private static let conversations = whatsAppIDs.union([
        "ru.keepcoder.telegram", "org.telegram.desktop", "org.telegram.telegram", "com.tdesktop.telegram",
        "com.tinyspeck.slackmacgap", "com.microsoft.teams", "com.microsoft.teams2",
        "com.hnc.discord", "org.whispersystems.signal-desktop"
    ])
    private static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
        "com.google.chrome.canary", "org.mozilla.firefox", "com.brave.browser",
        "com.microsoft.edgemac", "company.thebrowser.browser", "com.vivaldi.vivaldi"
    ]

    var supportsCalls: Bool {
        Self.conversations.contains(bundle) || Self.browsers.contains(bundle)
            || ["us.zoom.xos", "com.apple.facetime", "com.cisco.webexmeetingsapp",
                "com.cisco.webex2", "com.skype.skype"].contains(bundle)
    }

    var isWhatsApp: Bool { Self.whatsAppIDs.contains(bundle) }
    var callIdentity: CallCandidate { CallCandidate(pid: pid, app: name, launched: launched) }

    /// Native WhatsApp has its own call window. Do not enumerate other apps,
    /// browser tabs or documents just because focus moved away from that window.
    @MainActor static func runningWhatsApp() -> [Self] {
        whatsAppBundles.compactMap { id in
            guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { !$0.isTerminated && $0.activationPolicy == .regular }) else { return nil }
            return resolve(process.processIdentifier)
        }
    }

    static func isChat(_ id: String) -> Bool {
        conversations.contains(id) || ["com.apple.ichat", "com.apple.mobilesms", "com.tencent.xinwechat"].contains(id)
    }

    func surface(windowTitle: String?) -> ReadingSurface {
        if Self.isChat(bundle) { return .conversation }
        guard Self.browsers.contains(bundle) else { return .document }
        let title = windowTitle?.lowercased() ?? ""
        // Browsers may append their own name after the page title.
        let segments = title.split { "-–—|".contains($0) }
        if segments.contains(where: { segment in
            let part = segment.trimmingCharacters(in: .whitespaces)
            return part.hasSuffix("whatsapp") || part.hasSuffix("whatsapp web")
                || part.contains("telegram web") || part == "slack"
        }) {
            return .conversation
        }
        return .browser
    }
}
