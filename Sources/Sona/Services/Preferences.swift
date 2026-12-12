import AppKit
import AVFoundation
import Speech
import SonaCore

enum WritingProvider: String, Codable, CaseIterable {
    case build, api, local

    var name: String {
        switch self {
        case .build: return "Grok Build"
        case .api: return "xAI API"
        case .local: return "Local only"
        }
    }
}

struct Preferences: Codable, Equatable {
    var finishedSetup = false
    var shortcuts = false
    var useCloudSpeech = false
    var hasKey = false
    var cleanGrammar = false
    private var writingChoice: WritingProvider?
    var lexicon = ""
    var language = String((Locale.preferredLanguages.first ?? "en").prefix(2)).lowercased()
    var macAudio = false
    var screenText = false
    var detectCalls = false
    var presentation = false

    var writing: WritingProvider {
        get { writingChoice ?? .local }
        set {
            // An opt-in to automatically send dictations is specific to one provider.
            if newValue != writing { cleanGrammar = false }
            writingChoice = newValue
        }
    }

    static func load(buildInstalled: Bool) -> Preferences {
        restore(UserDefaults.standard.data(forKey: "preferences.v1"), buildInstalled: buildInstalled)
    }

    static func restore(_ data: Data?, buildInstalled: Bool) -> Preferences {
        var settings = data.flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        // Before provider selection existed, a saved key meant writing used the API.
        if settings.writingChoice == nil {
            settings.writingChoice = settings.hasKey ? .api : (buildInstalled ? .build : .local)
            if !settings.hasKey { settings.cleanGrammar = false }
        }
        if !settings.hasKey { settings.useCloudSpeech = false }
        if settings.writing == .local || (settings.writing == .api && !settings.hasKey) {
            settings.cleanGrammar = false
        }
        return settings
    }

    mutating func forgetKey() {
        hasKey = false
        useCloudSpeech = false
        if writing == .api { writing = .local }
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "preferences.v1")
        }
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
    }
}

struct Access: Equatable {
    var microphone = false
    var speech = false
    var accessibility = false
    var screen = false
    var localRecognizer = false

    @MainActor static func current() -> Access {
        Access(microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               speech: SFSpeechRecognizer.authorizationStatus() == .authorized,
               accessibility: AXIsProcessTrusted(), screen: CGPreflightScreenCaptureAccess(),
               localRecognizer: VoiceCapture.localAvailable)
    }

    static var supportsMacAudio: Bool {
        if #available(macOS 13, *) { return true }
        return false
    }

    static func allowSpeech(cloud: Bool) async throws {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic == .notDetermined {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.microphone }
        } else if mic != .authorized { throw VoiceError.microphone }
        guard !cloud else { return }
        try Task.checkCancellation()
        guard await VoiceCapture.localAvailable else { throw VoiceError.unsupported }
        var state = SFSpeechRecognizer.authorizationStatus()
        if state == .notDetermined {
            try Task.checkCancellation()
            state = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard state == .authorized else { throw VoiceError.speechAccess }
    }

    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
