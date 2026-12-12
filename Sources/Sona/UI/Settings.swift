import SwiftUI
import SonaCore

struct SonaSettings: View {
    @ObservedObject var model: SonaModel
    @State private var key = ""
    @State private var dictionary = ""
    @State private var removing = false
    @State private var keyEditor = false
    private static let languages = Locale.isoLanguageCodes.filter { $0.count == 2 }
        .map { (code: $0, name: Preferences.languageName($0)) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings").font(Studio.title(32, .bold)).tracking(-0.85)
                    .accessibilityAddTraits(.isHeader).padding(.bottom, 2)
                controlShortcuts
                section("Voice & writing") { voice }
                section("Privacy & capture") { privacy }
                section("Personal dictionary") { words }
                section("Coding agents") { agents }
            }
            .frame(maxWidth: 680).padding(.horizontal, 45).padding(.top, 19).padding(.bottom, 50)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            dictionary = model.prefs.lexicon
            #if DEBUG
            if model.reviewDetail == "settings-key" { keyEditor = true; removing = true }
            #endif
        }
        .onChange(of: model.prefs.writing) { _ in
            key = ""
            keyEditor = false
            removing = false
        }
        .onDisappear {
            key = ""
            if !model.review, model.prefs.lexicon != dictionary { model.prefs.lexicon = dictionary }
        }
    }

    private var controlShortcuts: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard").foregroundColor(Studio.tint)
                Text("Control shortcuts").font(Studio.title(15))
                if model.prefs.shortcuts {
                    Text(model.connected ? "All apps" : (model.controlScope == .local ? "Sona only" : "Unavailable"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(model.connected ? Studio.positive : Studio.secondary)
                }
                Spacer()
                if model.controlScope != .off {
                    Button(model.phase.isTestingControl ? "End test" : "Test Control") {
                        if model.phase.isTestingControl { model.cancel() } else { model.testControl() }
                    }
                    .buttonStyle(Press(.neutral, small: true))
                    .disabled(!model.phase.isTestingControl && (!model.phase.canStart || model.phase.ownsEscape))
                    .help("Check a tap without recording audio")
                }
                toggle($model.prefs.shortcuts, "Control shortcuts")
            }
            Text(controlDetail).font(.system(size: 12.5)).foregroundColor(Studio.secondary)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if model.prefs.shortcuts && !model.connected {
                HStack(spacing: 8) {
                    Button(model.controlAction, action: model.requestControls).buttonStyle(Press(.accent, small: true))
                    if model.access.accessibility {
                        Button("Accessibility…") { Access.openPrivacy("Accessibility") }
                            .buttonStyle(Press(.neutral, small: true))
                    }
                    Button("Show Sona in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.buttonStyle(Press(.bare, small: true))
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16).sheetSurface()
    }

    private var controlDetail: String {
        if !model.prefs.shortcuts {
            return "Enable Control to start and finish a thought with a tap. Other shortcuts pass through."
        }
        if model.connected {
            return "Tap to dictate or finish, double-tap for captions, hold to proofread, or add Option to translate."
        }
        let reason = model.access.accessibility
            ? "Accessibility is on, but the system shortcut didn’t connect. Try reconnecting."
            : "To dictate outside Sona, allow it in Privacy & Security → Accessibility."
        return reason + " If Sona is already on, remove it and add this copy again, then reopen Sona."
    }

    @ViewBuilder private var voice: some View {
        row("Speech recognition", model.prefs.useCloudSpeech ?
            "Sends audio to the separately billed xAI API during capture." :
            (model.access.localRecognizer ? "Apple Speech transcribes audio on this Mac." :
                "On-device speech isn’t available for your current language.")) {
            Picker("", selection: $model.prefs.useCloudSpeech) {
                Text("On this Mac").tag(false)
                Text("xAI streaming").tag(true).disabled(!model.prefs.hasKey)
            }.labelsHidden().frame(width: 161).accessibilityLabel("Speech recognition").disabled(!model.phase.canStart)
        }
        rule
        row("Writing assistant", writingDetail) {
            Picker("", selection: $model.prefs.writing) {
                ForEach(WritingProvider.allCases, id: \.self) { Text($0.name).tag($0) }
            }.labelsHidden().frame(width: 161).accessibilityLabel("Writing assistant")
                .disabled(!model.phase.canStart || model.makingBrief != nil || model.buildCheck == .checking)
        }
        if model.prefs.writing == .build { buildConnection }
        rule
        row("Grammar cleanup", model.prefs.writing == .local ?
            "Choose a writing assistant to check dictations automatically." :
            "Also send dictations to \(model.prefs.writing.name) before insertion. Sona skips slow edits and rejects added or missing words.") {
            toggle($model.prefs.cleanGrammar, "Grammar cleanup").disabled(model.writer.issue != nil || !model.phase.canStart)
        }
        rule
        row("Read in", "Translate only when you press Control + Option.") {
            Picker("", selection: $model.prefs.language) {
                ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
            }.labelsHidden().frame(width: 161).accessibilityLabel("Reading language")
        }
        rule
        apiKey
    }

    private var writingDetail: String {
        switch model.prefs.writing {
        case .build: return "Proofreading, translations and briefs use your Grok Build login. Build saves requests in its session history."
        case .api: return "Send requested text to the xAI API for proofreading, translations and briefs. API usage is billed separately."
        case .local: return "Check spacing and capitalization on this Mac. Translations and AI briefs are off."
        }
    }

    private var buildConnection: some View {
        HStack(spacing: 10) {
            if model.buildInstalled {
                switch model.buildCheck {
                case .untested:
                    Label("Grok Build CLI found · No API key needed", systemImage: "terminal")
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Checking with a sample sentence…")
                case .connected:
                    Label("Connected to Grok Build · Grok 4.7", systemImage: "checkmark.circle.fill")
                        .foregroundColor(Studio.positive)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.circle").foregroundColor(Studio.alert)
                }
                Spacer(minLength: 5)
                Button(model.buildCheck == .checking ? "Cancel" : "Test connection", action: model.testBuild)
                    .buttonStyle(Press(.neutral, small: true)).fixedSize()
                    .help("Check your sign-in with a sample sentence, without sending a thought.")
            } else {
                Label(BuildFailure.missing.localizedDescription, systemImage: "terminal")
                Spacer(minLength: 5)
                Link("Setup ↗", destination: URL(string: "https://docs.grok.com/build/cli/reference")!)
                    .foregroundColor(Studio.tint).fixedSize()
            }
        }
        .font(.system(size: 12.5, weight: .medium)).foregroundColor(Studio.secondary)
        .padding(.horizontal, 12).padding(.vertical, 9).background(Studio.shape(10).fill(Studio.well))
    }

    @ViewBuilder private var apiKey: some View {
        let needsKey = !model.prefs.hasKey && model.prefs.writing == .api
        row("xAI API key", "Only xAI streaming and API writing need a key. Usage is billed separately. Your key stays in Keychain.") {
            if keyEditor || needsKey {
                Link("Get a key ↗", destination: URL(string: "https://console.x.ai/")!)
                    .font(.system(size: 12, weight: .medium)).foregroundColor(Studio.tint)
            } else {
                HStack {
                    if model.prefs.hasKey {
                        Label("Saved", systemImage: "key.fill").font(.caption).foregroundColor(Studio.positive)
                    }
                    Button(model.prefs.hasKey ? "Change" : "Add key…") { keyEditor = true }
                        .buttonStyle(Press(.neutral, small: true))
                }
            }
        }
        if keyEditor || needsKey {
            HStack {
                SecureField("Paste your xAI key", text: $key).textFieldStyle(.roundedBorder)
                Button("Save key") {
                    if model.saveKey(key) {
                        key = ""
                        keyEditor = false
                        removing = false
                    }
                }.buttonStyle(Press(.ink, small: true)).disabled(key.isEmpty || !model.phase.canStart)
                if model.prefs.hasKey {
                    Button(removing ? "Confirm removal" : "Remove") {
                        if removing { model.removeKey(); key = ""; keyEditor = false }
                        removing.toggle()
                    }.buttonStyle(Press(.destructive, small: true)).disabled(!model.phase.canStart || model.makingBrief != nil)
                }
                if !needsKey {
                    Button("Cancel") { key = ""; keyEditor = false; removing = false }
                        .buttonStyle(Press(.bare, small: true))
                }
            }
        }
    }

    @ViewBuilder private var privacy: some View {
        row("Presentation mode", "Remove the floating Lens. Use the menu bar to stop. Share one app window for privacy; a display share can include Sona.") {
            toggle($model.prefs.presentation, "Presentation mode")
        }
        rule
        row("Recognize calls", "Suggest notes for WhatsApp calls even in the background, and for supported apps in front. Recording needs confirmation.") {
            toggle($model.prefs.detectCalls, "Recognize calls")
        }
        if model.prefs.detectCalls { callStatus }
        rule
        row("Mac audio", Access.supportsMacAudio ?
            "Include the other side of a call and use Mac audio for captions. When off, Sona uses only your mic." :
            "Requires macOS 13. Microphone captions still work.") {
            toggle($model.prefs.macAudio, "Mac audio").disabled(!model.access.screen || !Access.supportsMacAudio)
        }
        rule
        row("Read images with Vision", "When translation can’t find accessible text, read the front window locally. Sona never saves the image.") {
            toggle($model.prefs.screenText, "Vision OCR").disabled(!model.access.screen)
        }
        if !model.access.screen {
            Button("Allow screen capture for Mac audio or Vision…", action: model.requestScreen)
                .buttonStyle(Press(.neutral, small: true))
        }
        rule
        HStack {
            Button("Microphone privacy ↗") { Access.openPrivacy("Microphone") }.buttonStyle(Press(.bare, small: true))
            Button("Speech privacy ↗") { Access.openPrivacy("SpeechRecognition") }.buttonStyle(Press(.bare, small: true))
            Spacer()
            Button("Check access", action: model.refreshAccess).buttonStyle(Press(.neutral, small: true))
        }
    }

    private var callStatus: some View {
        HStack(spacing: 9) {
            if !model.access.accessibility {
                Label("Paused until Sona has Accessibility access.", systemImage: "pause.circle.fill")
                    .foregroundColor(Studio.alert)
                Spacer(minLength: 4)
                Button("Allow Accessibility…", action: model.requestAccessibility)
                    .buttonStyle(Press(.neutral, small: true)).fixedSize()
            } else {
                if let call = model.calls.following ?? model.suggestedCall {
                    Label("\(call.app) call detected", systemImage: "phone.fill")
                } else {
                    Label("Checking for call controls", systemImage: "checkmark.circle.fill")
                }
                Spacer(minLength: 4)
                Text(model.canUseMacAudio ? "Mac audio enabled" : "Mic only").foregroundColor(Studio.secondary)
            }
        }
        .font(.system(size: 12.5, weight: .medium)).foregroundColor(Studio.positive)
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Studio.shape(10).fill(Studio.well))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("One term per line for casing, or teach a correction:  so nah = Sona")
                .font(.system(size: 13)).foregroundColor(Studio.secondary)
            Editor(text: $dictionary, monospaced: true).frame(height: 106).insetField()
                .accessibilityLabel("Dictionary entries")
            HStack {
                Text("Applied locally. Up to 256 entries.").font(.caption).foregroundColor(Studio.secondary)
                Spacer()
                Button("Apply") { model.prefs.lexicon = dictionary }
                    .buttonStyle(Press(.neutral, small: true)).disabled(dictionary == model.prefs.lexicon)
            }
        }
    }

    private var agents: some View {
        let executable = Bundle.main.executableURL?.path ?? "Sona"
        let config = ["mcpServers": ["sona": ["command": executable, "args": ["--mcp"]] as [String: Any]]]
        return VStack(alignment: .leading, spacing: 12) {
            Text("Local MCP server").font(.system(size: 14, weight: .semibold))
            Text("Add Sona to your agent’s MCP configuration, then choose Share with agents on individual thoughts. Read-only over standard input and output. Nothing listens on a network port.")
                .font(.system(size: 13)).foregroundColor(Studio.secondary).lineSpacing(3)
            HStack {
                Text("Sona --mcp").font(Studio.number(12)).textSelection(.enabled)
                Spacer()
                Button("Copy MCP config") {
                    if let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes]) {
                        model.copy(String(decoding: data, as: UTF8.self))
                    }
                }.buttonStyle(Press(.neutral, small: true))
            }
        }
    }

    private func toggle(_ value: Binding<Bool>, _ name: String) -> some View {
        Toggle(name, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
            .accessibilityLabel(Text(name))
    }

    private var rule: some View { Rectangle().fill(Studio.hairline).frame(height: 1) }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SmallLabel(title).padding(.leading, 5)
            VStack(alignment: .leading, spacing: 15) { content() }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading).sheetSurface()
        }
    }

    private func row<Content: View>(_ name: String, _ detail: String,
                                    @ViewBuilder control: () -> Content) -> some View {
        HStack(spacing: 25) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 14, weight: .medium))
                Text(detail).font(.system(size: 12.5)).foregroundColor(Studio.secondary)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control()
        }
    }
}
