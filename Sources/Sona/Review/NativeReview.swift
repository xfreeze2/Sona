#if DEBUG
import SwiftUI
import SonaCore

/// Offline visual regression fixtures. No permission requests, real audio,
/// saved preferences, desktop images, production library or provider calls.
@MainActor
enum NativeReview {
    static let windows = [
        "welcome", "cloud", "request", "practice", "finishing", "permission", "retry", "connect", "empty", "stream", "brief",
        "transcript", "brief-edit", "original", "edit", "write", "search", "no-match", "sharing",
        "remove", "presentation", "settings", "settings-new", "settings-key", "compact", "call-offer",
        "editing-tools", "recovered", "brief-making", "settings-checking", "settings-failed",
        "settings-missing", "settings-local", "settings-api", "settings-calls-paused",
        "control-local", "settings-control-retry"
    ]

    static func render(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (theme, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let appearance = NSAppearance(named: name)!
            NSApp.appearance = appearance
            for scene in windows {
                try autoreleasepool {
                    let model = fixture(scene)
                    let compact = ["compact", "control-local", "settings-checking", "settings-failed", "settings-missing"].contains(scene)
                    let full = ["settings", "settings-new", "settings-key", "settings-calls-paused", "settings-control-retry"].contains(scene)
                    let size = CGSize(width: compact || scene == "settings-calls-paused" ? 730 : 904,
                                      height: compact ? 620 : (full ? 1820 : 738))
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                          styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
                                          backing: .buffered, defer: false)
                    window.titleVisibility = .hidden
                    window.titlebarAppearsTransparent = true
                    window.contentView = NSHostingView(rootView: RootView(model: model))
                    try capture(window, size, appearance, folder.appendingPathComponent("\(scene)-\(theme).png"))
                }
            }
            for (scene, phase) in overlays() {
                try autoreleasepool {
                    let model = fixture("stream")
                    model.prefs.useCloudSpeech = scene == "call" || scene == "consent"
                    model.prefs.hasKey = model.prefs.useCloudSpeech
                    if scene == "call-mic" || scene == "consent-mic" { model.prefs.macAudio = false }
                    model.session.begin(phase)
                    if scene == "captions" {
                        model.signal.apply(VoiceUpdate(
                            text: "Before we record the last crossing, let’s walk to the pier and listen for the sound of the water under the boards.",
                            source: "Mac", level: 0.65))
                    }
                    if scene == "silent" || scene == "unlinked" {
                        model.controlScope = scene == "silent" ? .global : .off
                        model.signal.text = ""
                    }
                    if scene == "control-test" { model.controlScope = .local }
                    if scene == "caption-wrap" {
                        model.signal.text = "At the north end, you hear bicycles on the cobbles. Then you cross "
                            + "the footbridge and it gets very quiet. Listen to the water under the boards. "
                            + "In a few seconds you’ll hear the ferry bell."
                    }
                    if scene == "call" { model.signal.source = "Mic + Mac" }
                    if scene == "reply" { model.signal.text = "Yes, I’ll bring the recorder with me." }
                    let panel = LensPanel(model: model)
                    precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel))
                    try capture(panel, phase.lensSize, appearance, folder.appendingPathComponent("lens-\(scene)-\(theme).png"))
                }
            }
        }
        print("Rendered \(windows.count) window and \(overlays().count) Lens states in each appearance.")
    }

    private static func capture(_ window: NSWindow, _ size: CGSize, _ appearance: NSAppearance,
                                _ path: URL) throws {
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.setContentSize(size)
        guard let host = window.contentView else { throw CocoaError(.fileReadUnknown) }
        host.appearance = appearance
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.065))
        host.layoutSubtreeIfNeeded()
        let view = window is LensPanel ? host : host.superview ?? host
        var png: Data?
        appearance.performAsCurrentDrawingAppearance {
            view.displayIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                png = bitmap.representation(using: .png, properties: [:])
            }
        }
        window.close()
        guard let png, png.count > 800 else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: path, options: .atomic)
    }

    private static func overlays() -> [(String, SessionPhase)] {
        let call = CallCandidate(pid: 123, app: "WhatsApp")
        let note = Thought(kind: .dictation, text: "Let’s start at the north pier and walk toward the old ferry landing.")
        let translated = Thought(kind: .translation, text: "Can you bring the recorder to the pier tomorrow morning?",
                                 language: "es")
        let long = Thought(kind: .translation, text: String(repeating: "If the ferry arrives early, let’s meet on the steps by the river. ", count: 9),
                           language: "pt")
        return [
            ("control-test", .controlTest(received: false)), ("control-received", .controlTest(received: true)),
            ("dictation", .listening(.dictate)), ("silent", .listening(.idea)), ("unlinked", .listening(.idea)),
            ("captions", .listening(.captions)), ("caption-wrap", .listening(.captions)),
            ("call", .listening(.call(call))), ("consent", .consent(call)), ("manual", .consent(nil)),
            ("call-mic", .listening(.call(call))), ("consent-mic", .consent(call)),
            ("call-gone", .notice("Can’t confirm the WhatsApp call. No recording started.", problem: true)),
            ("prepare", .working("Getting ready…")), ("finish", .working("Finishing…")),
            ("check-call", .working("Checking for a call…")), ("grammar", .working("Checking wording…")),
            ("writing", .working("Writing in Portuguese…")),
            ("proofread", .working("Proofreading…")), ("translate", .working("Translating Spanish…")),
            ("translation", .translation(translated)), ("long", .translation(long)), ("reply", .listening(.reply("es"))),
            ("result", .insertion(note, armed: false)), ("place", .insertion(note, armed: true)),
            ("done", .notice("Proofread  ·  ⌘Z to undo", problem: false)),
            ("interrupted", .notice("Capture interrupted. Partial text saved to Thought Stream.", problem: true)),
            ("build", .notice(BuildFailure.signIn.localizedDescription, problem: true)),
            ("error", .notice(ProviderError.missingKey.localizedDescription, problem: true))
        ]
    }

    private static func fixture(_ name: String) -> SonaModel {
        let model = SonaModel(review: true)
        model.reviewDetail = name
        model.prefs.language = "en"
        model.prefs.shortcuts = true
        model.prefs.writing = .build
        model.buildInstalled = true
        model.prefs.macAudio = true
        model.prefs.lexicon = "so nah = Sona\nRío de la Plata"
        model.controlScope = .global
        model.access = Access(microphone: true, speech: true, accessibility: true, screen: true, localRecognizer: true)
        model.firstWords = "Let’s open the river walk with the sound of the ferry bell."
        model.signal.apply(VoiceUpdate(text: model.firstWords, source: "Mic", level: 0.6))
        model.page = .stream
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(11 * 3600 + 42 * 60)
        let thought = Thought(created: start, kind: .idea,
                              text: "What if the map had no pins? Each stop on the river walk could start with a sound. A ferry bell, a bicycle, the boards on the old pier.",
                              duration: 14)
        let reply = Thought(created: start.addingTimeInterval(-19 * 60), kind: .translation,
                            origin: "WhatsApp", text: "Can you bring the recorder to the pier tomorrow morning?",
                            original: "¿Puedes traer la grabadora al muelle mañana por la mañana?", language: "es")
        let turns = [Turn(seconds: 3, speaker: "Mic", text: "Let’s open with the ferry bell and leave the map until later."),
                     Turn(seconds: 8, speaker: "Speaker 1", text: "I’ll record the morning crossing on Friday."),
                     Turn(seconds: 22, speaker: "Mic", text: "Can we get a version with just the river?")]
        let call = Thought(created: start.addingTimeInterval(-65 * 60), kind: .call, origin: "FaceTime",
                           text: turns.map(\.text).joined(separator: "\n"), turns: turns, duration: 432,
                           brief: Brief(title: "A walking guide to the river",
                                        summary: "Start with the sound of the morning ferry. Introduce the map after the first crossing.",
                                        decisions: ["Open with the ferry bell."],
                                        actions: ["Record the morning crossing on Friday."],
                                        questions: ["Can we get a take with just the river?"]), shared: true)
        let chat = Thought(created: start.addingTimeInterval(-93 * 60), kind: .dictation, origin: "Messages",
                           text: "Meet me at the north pier at eight", duration: 4)
        model.items = [thought, reply, call, chat]
        model.expanded = thought.id
        switch name {
        case "welcome": model.page = .welcome
        case "cloud":
            model.page = .welcome
            model.access.localRecognizer = false
            model.prefs.hasKey = false
        case "request":
            model.page = .practice
            model.signal.reset()
            model.access.microphone = false
            model.session.begin(.working("Getting ready…"))
        case "practice": model.page = .practice; model.session.begin(.listening(.idea))
        case "finishing": model.page = .practice; model.session.begin(.working("Finishing…"))
        case "permission": model.page = .practice; model.access.microphone = false
        case "retry": model.page = .practice; model.banner = "No speech was detected."
        case "connect", "empty":
            if name == "connect" { model.page = .connect } else { model.items = [] }
            model.prefs.shortcuts = false
            model.controlScope = .off
            model.access.accessibility = false
        case "control-local": model.controlScope = .local; model.access.accessibility = false
        case "settings-control-retry": model.page = .settings; model.controlScope = .local
        case "brief-making": model.makingBrief = thought.id
        case "brief", "transcript", "brief-edit": model.items = [call, chat]; model.expanded = call.id
        case "original": model.items = [reply, chat]; model.expanded = reply.id
        case "write": model.composing = true
        case "call-offer":
            model.prefs.detectCalls = true
            let candidate = CallCandidate(pid: 123, app: "WhatsApp")
            model.processProbe(candidate)
            model.processProbe(candidate)
        case "recovered":
            var draft = VoiceResult(text: "Let's record the river on Friday before", turns: [], duration: 4)
            draft.interrupted = true
            guard case .save(let recovered) = draft.next(for: .dictate) else { preconditionFailure() }
            model.items = [recovered, thought, chat]
            model.expanded = recovered.id
        case "editing-tools":
            let fixed = Thought(created: start, kind: .proofread, origin: "Mail",
                                text: "The recordings are ready.", original: "the recordings is ready")
            let subtitles = Thought(created: start.addingTimeInterval(-80), kind: .captions,
                                    text: "Listen to the sound of the river under the boards.", duration: 48)
            model.items = [fixed, subtitles]
            model.expanded = fixed.id
        case "search": model.search = "pier"; model.items = [reply, chat]; model.searchFocus = true
        case "no-match": model.search = "newspaper"; model.items = []; model.searchFocus = true
        case "presentation": model.prefs.presentation = true; model.session.begin(.listening(.captions))
        case "settings":
            model.page = .settings
            model.buildCheck = .connected
            model.prefs.detectCalls = true
        case "settings-calls-paused":
            model.page = .settings
            model.prefs.detectCalls = true
            model.prefs.macAudio = false
            model.controlScope = .local
            model.access.accessibility = false
            model.access.screen = false
        case "settings-checking": model.page = .settings; model.buildCheck = .checking
        case "settings-failed": model.page = .settings; model.buildCheck = .failed(BuildFailure.limit.localizedDescription)
        case "settings-missing": model.page = .settings; model.buildInstalled = false
        case "settings-local": model.page = .settings; model.prefs.writing = .local
        case "settings-api": model.page = .settings; model.prefs.writing = .api
        case "settings-key":
            model.page = .settings
            model.prefs.writing = .api
            model.prefs.hasKey = true
            model.prefs.useCloudSpeech = true
        case "settings-new":
            model.page = .settings
            model.prefs = Preferences.restore(nil, buildInstalled: true)
            model.access = Access(localRecognizer: true)
            model.controlScope = .off
        default: break
        }
        return model
    }
}
#endif
