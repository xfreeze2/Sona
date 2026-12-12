import SwiftUI
import SonaCore

struct Onboarding: View {
    @ObservedObject var model: SonaModel
    @State private var cloud = false
    @State private var key = ""
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Group {
                switch model.page {
                case .practice: practice
                case .connect: connect
                default: welcome
                }
            }
            .transition(.opacity.combined(with: still ? .identity : .offset(y: 8)))
            .frame(maxWidth: .infinity)
            Spacer(minLength: 24)
        }
        .frame(maxHeight: .infinity)
        .animation(still ? nil : .easeOut(duration: 0.22), value: model.page)
        .onAppear { cloud = model.prefs.useCloudSpeech || !model.access.localRecognizer }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            Signature(size: cloud ? 72 : 88)
            Text("Think out loud.").font(Studio.title(44, .bold)).tracking(-1.35).padding(.top, 6)
            Text("Say a sentence. Sona will turn it into your first thought.")
                .font(.system(size: 16)).foregroundColor(Studio.secondary).padding(.top, 10)
            if cloud && !model.prefs.hasKey {
                SecureField("xAI API key", text: $key).textFieldStyle(.plain)
                    .padding(.horizontal, 13).frame(width: 330, height: 40)
                    .insetField().padding(.top, 19)
            }
            Button(action: begin) {
                Label("Try dictation", systemImage: "waveform").frame(minWidth: 148)
            }.buttonStyle(Press(.signal)).padding(.top, 24)
                .disabled(cloud && !model.prefs.hasKey && key.isEmpty)
            HStack(spacing: 6) {
                Image(systemName: cloud ? "cloud" : "lock")
                Text(cloud ? "Audio goes to the xAI API, billed separately from Grok Build." :
                        "Apple Speech transcribes your voice on this Mac. No API key needed.")
            }.font(.system(size: 12)).foregroundColor(Studio.secondary).padding(.top, 14)
            if model.access.localRecognizer {
                Button(cloud ? "Use on-device speech" : "Use xAI streaming instead") { cloud.toggle(); key = "" }
                    .buttonStyle(Press(.bare, small: true)).padding(.top, 7)
            } else {
                Text("On-device speech isn’t available for this Mac’s language.")
                    .font(.system(size: 12)).foregroundColor(Studio.secondary).padding(.top, 9)
            }
        }
    }

    private func begin() {
        if cloud && !model.prefs.hasKey {
            guard model.saveKey(key) else { return }
            key = ""
        }
        model.prefs.useCloudSpeech = cloud
        model.speak(.idea)
    }

    private var practice: some View {
        let missingMic = !model.access.microphone
        let missingPermission = missingMic || (!model.prefs.useCloudSpeech && !model.access.speech)
        let permission = missingMic ? "Microphone" : "Speech Recognition"
        return VStack(spacing: 19) {
            SmallLabel(model.prefs.useCloudSpeech ? "Transcribing with xAI" : "On this Mac")
            if !model.phase.canStart {
                PracticeSignal(signal: model.signal, phase: model.phase, awaitingPermission: missingPermission)
                HStack {
                    Button("Finish thought", action: model.stop).buttonStyle(Press(.signal))
                        .disabled(!model.phase.isListening)
                    Button("Cancel") { model.cancel(); model.page = .welcome }.buttonStyle(Press(.bare))
                }
            } else {
                Text(missingPermission ? "Allow \(permission)" : "Ready for another try?")
                    .font(Studio.title(30, .bold))
                Text(missingPermission ? "Enable Sona in Privacy & Security, then try again." :
                        "Say one sentence, then choose Finish thought.")
                    .font(.system(size: 14)).foregroundColor(Studio.secondary)
                HStack {
                    Button("Try again") { model.speak(.idea) }.buttonStyle(Press(.signal))
                    if missingPermission {
                        Button("Privacy settings") { Access.openPrivacy(missingMic ? "Microphone" : "SpeechRecognition") }
                            .buttonStyle(Press(.neutral))
                    }
                    Button("Go back") { model.cancel(); model.page = .welcome }.buttonStyle(Press(.bare))
                }
            }
        }
    }

    private var connect: some View {
        VStack(spacing: 14) {
            Label("Saved to Thought Stream", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold)).foregroundColor(Studio.positive)
            Text("“\(model.firstWords)”").font(Studio.title(26)).lineSpacing(2)
                .lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 570).padding(.bottom, 10)
            Text("One key, wherever you write.").font(.system(size: 18, weight: .semibold))
            HStack(spacing: 0) {
                shortcut(["⌃"], "Dictate")
                shortcut(["⌃"], "Hold to proofread", hold: true)
                shortcut(["⌃", "⌃"], "Live captions")
                shortcut(["⌃", "⌥"], "Translate")
            }.padding(.vertical, 21).padding(.horizontal, 12).sheetSurface().frame(maxWidth: 574)
            Text("Enable Control to dictate in Sona. Allow Accessibility to use it in other apps.\n\(writingNote)")
                .font(.system(size: 13)).lineSpacing(3).foregroundColor(Studio.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 535)
            HStack(spacing: 8) {
                if !model.connected {
                    Button(model.controlAction, action: model.requestControls).buttonStyle(Press(.signal))
                }
                Button("Open Thought Stream", action: model.finishSetup)
                    .buttonStyle(Press(model.connected ? .signal : .neutral))
            }.padding(.top, 4)
        }
    }

    private var writingNote: String {
        switch model.prefs.writing {
        case .build: return "Grok Build keeps requested edits, translations and briefs in its session history."
        case .api: return "Requested edits, translations and briefs use your xAI API key."
        case .local: return "Choose a writing assistant in Settings for translation and AI briefs."
        }
    }

    private func shortcut(_ values: [String], _ label: String, hold: Bool = false) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 3) {
                if hold { Text("Hold").font(.system(size: 11, weight: .medium)).foregroundColor(Studio.quiet) }
                ForEach(values.indices, id: \.self) { i in Keycap(value: values[i]) }
            }
            Text(label).font(.system(size: 12, weight: .medium))
        }.frame(maxWidth: .infinity)
    }
}

private struct PracticeSignal: View {
    @ObservedObject var signal: LiveSignal
    let phase: SessionPhase
    let awaitingPermission: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    private var prompt: String {
        if case .working(let title) = phase { return title }
        return "What would you like to remember?"
    }

    private var caption: String {
        if phase.isListening { return "Listening · Finish when your sentence is complete." }
        if awaitingPermission { return "Check for a permission request from macOS." }
        return signal.text.isEmpty ? "Sona saves text, not recordings." : prompt
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                LevelMark(strength: still ? 0.42 : 0.18 + 0.82 * CGFloat(signal.level).squareRoot())
                    .frame(maxWidth: 420).frame(height: 72).opacity(0.9)
                SonaMark(size: 46).shadow(color: Studio.tint.opacity(0.2), radius: 8, y: 4)
            }.animation(still ? nil : Animation.linear(duration: 0.08), value: signal.level)
            Text(signal.text.isEmpty ? prompt : signal.text)
                .font(Studio.title(28)).lineLimit(3).truncationMode(.head)
                .multilineTextAlignment(.center).frame(maxWidth: 575, minHeight: 96)
            Text(caption).font(.system(size: 13)).foregroundColor(Studio.secondary)
        }
    }
}