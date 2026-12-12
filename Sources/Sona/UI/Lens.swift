import CoreText
import SwiftUI
import SonaCore

extension SessionPhase {
    var lensSize: CGSize {
        switch self {
        case .idle, .reading: return .zero
        case .controlTest: return CGSize(width: 388, height: 84)
        case .working: return CGSize(width: 312, height: 72)
        case .listening(.captions): return CGSize(width: 616, height: 168)
        case .listening: return CGSize(width: 388, height: 116)
        case .consent: return CGSize(width: 424, height: 236)
        case .translation(let note): return resultSize(note.text, width: 442)
        case .insertion(_, true): return CGSize(width: 324, height: 76)
        case .insertion(let note, false): return resultSize(note.text, width: 396)
        case .notice(_, let problem): return CGSize(width: problem ? 420 : 342, height: problem ? 88 : 72)
        }
    }

    private func resultSize(_ text: String, width: CGFloat) -> CGSize {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let sample = String(text.prefix(900)) as NSString
        let bounds = sample.boundingRect(with: CGSize(width: width - 40, height: 220),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading],
                                         attributes: [.font: NSFont.systemFont(ofSize: 16), .paragraphStyle: paragraph])
        return CGSize(width: width, height: min(330, max(160, 135 + ceil(bounds.height))))
    }

    var isCaption: Bool {
        if case .listening(.captions) = self { return true }
        return false
    }
}

private struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// One surface for every intent. Only its recording child subscribes to audio levels.
struct Lens: View {
    @ObservedObject var model: SonaModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var inline = false

    var body: some View {
        let shape = Studio.shape(inline ? 18 : 24)
        content
            .foregroundColor(Studio.ink)
            .padding(.horizontal, inline ? 17 : 19).padding(.vertical, inline ? 13 : 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ZStack {
                if !inline && !opaque { Glass() }
                Studio.paper.opacity(opaque || inline ? 1 : (scheme == .dark ? 0.62 : 0.74))
                LinearGradient(colors: [Studio.tint.opacity(scheme == .dark ? 0.07 : 0.05), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if model.phase.isListening && !opaque {
                    RadialGradient(colors: [Studio.ocean.opacity(0.14), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: 150)
                }
            })
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.22 : 0.55),
                                                                Studio.edge.opacity(0.9)],
                                                        startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Studio.shade.opacity(inline ? 0 : 0.14), radius: inline ? 0 : 14, y: 6)
            .animation(still ? nil : .easeOut(duration: 0.16), value: model.phase.lensSize)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .reading: EmptyView()
        case .controlTest(let received):
            HStack(spacing: 12) {
                Image(systemName: received ? "checkmark.circle.fill" : "keyboard")
                    .font(.system(size: 20)).foregroundColor(received ? Studio.positive : Studio.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(received ? "Control received" : "Tap either Control key")
                        .font(.system(size: 14, weight: .semibold))
                    Text(model.connected ? "All apps · No audio recorded" : "Sona only · No audio recorded")
                        .font(.system(size: 12)).foregroundColor(Studio.secondary)
                }
                Spacer(minLength: 0)
                Button("End test", action: model.cancel).buttonStyle(Press(.neutral, small: true))
            }
        case .listening(let intent):
            ListeningView(signal: model.signal, intent: intent, cloud: model.prefs.useCloudSpeech,
                          controlScope: model.controlScope, review: model.review, stop: {
                model.target?.accountForLensClick()
                model.stop()
            }, cancel: model.cancel)
        case .working(let title):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                SonaMark(size: 26)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 0)
                GlyphButton("xmark", "Cancel", action: model.cancel)
            }
        case .translation(let note):
            result(note, translating: true)
        case .insertion(let note, false):
            result(note, translating: false)
        case .insertion(_, true):
            HStack(spacing: 12) {
                Image(systemName: "cursorarrow.click").font(.system(size: 19)).foregroundColor(Studio.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Click a text field").font(.system(size: 14, weight: .semibold))
                    Text("Esc to cancel").font(.system(size: 12)).foregroundColor(Studio.secondary)
                }
                Spacer()
                GlyphButton("xmark", "Cancel", action: model.cancel)
            }
        case .notice(let message, let issue):
            HStack(spacing: 10) {
                Image(systemName: issue ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundColor(issue ? Studio.alert : Studio.positive).font(.system(size: 18))
                Text(message).font(.system(size: 13, weight: .medium)).lineLimit(3)
                Spacer(minLength: 0)
                GlyphButton("xmark", "Dismiss", action: model.cancel)
            }
        case .consent(let call): consent(call)
        }
    }

    private func result(_ note: Thought, translating: Bool) -> some View {
        let language = Preferences.languageName(note.language ?? "en")
        let output = Preferences.languageName(note.translatedTo ?? model.prefs.language)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: translating ? "character.bubble" : "text.cursor")
                    .font(.system(size: 14, weight: .medium)).foregroundColor(Studio.tint)
                Text(translating ? "\(language)  →  \(output)" : "Ready to insert")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                GlyphButton("xmark", "Dismiss", action: model.cancel)
            }
            ScrollView {
                Text(note.text).font(.system(size: 16)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
            }
            .mask(VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
            })
            HStack(spacing: 8) {
                Button {
                    if translating { model.reply(to: note) } else { model.arm(note) }
                } label: {
                    Label(translating ? "Reply in \(language)" : "Click to insert",
                          systemImage: translating ? "mic.fill" : "cursorarrow.click")
                }
                .buttonStyle(Press(.signal))
                Button("Copy") { model.copy(note.text); model.cancel() }.buttonStyle(Press(.neutral))
                Spacer(minLength: 0)
                GlyphButton("arrow.up.right.square", "Open Thought Stream") {
                    model.cancel()
                    model.expanded = note.id
                    model.show(.stream)
                }
            }
        }
    }

    private func consent(_ call: CallCandidate?) -> some View {
        let source = model.canUseMacAudio ?
            "Includes your mic and \(call?.app ?? "Mac") audio." : "Mic only. Sona won’t capture the other side directly."
        let provider = model.prefs.useCloudSpeech ? "Audio goes to xAI for transcription." : "Speech stays on this Mac."
        let end = call == nil ? "No call detected. Stop manually." : "Stops when the call controls disappear."
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "phone.fill").foregroundColor(Studio.tint)
                Text(call.map { "\($0.app) call" } ?? "Manual call notes").font(.system(size: 14, weight: .semibold))
                Spacer()
                GlyphButton("xmark", "Dismiss", action: model.cancel)
            }
            Text("Does everyone agree?").font(Studio.title(25)).tracking(-0.5)
            Text("\(source) \(provider) \(end)")
                .font(.system(size: 13)).foregroundColor(Studio.secondary).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Button("Everyone agrees · Start") { model.speak(.call(call)) }.buttonStyle(Press(.signal))
                Button("Not now", action: model.cancel).buttonStyle(Press(.bare))
            }
        }
    }
}

struct ListeningView: View {
    @ObservedObject var signal: LiveSignal
    let intent: VoiceIntent
    let cloud: Bool
    let controlScope: ShortcutMonitor.Scope
    let review: Bool
    let stop: () -> Void
    let cancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    private var label: String {
        switch intent {
        case .captions: return "Live captions"
        case .call: return "Call notes"
        case .reply(let lang): return "Reply in " + Preferences.languageName(lang)
        case .idea, .dictate: return "Listening"
        }
    }

    private var hint: String {
        switch controlScope {
        case .global: return "Speak, then tap Control to finish."
        case .local: return "Tap Control in Sona or click Stop to finish."
        case .off: return "Speak, then click Stop to finish."
        }
    }

    var body: some View {
        let captions = intent == .captions
        VStack(alignment: .leading, spacing: captions ? 12 : 7) {
            HStack(spacing: 8) {
                LiveLevel(signal: signal).frame(width: 34, height: 26)
                Text(label).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
                Text(intent.mode == .call && signal.source == "Mic" ? "Mic only" : signal.source)
                    .font(.system(size: 11, weight: .medium)).foregroundColor(Studio.secondary)
                if cloud { Image(systemName: "cloud").help("Transcribing with xAI").accessibilityLabel("xAI") }
                Spacer(minLength: 0)
                Group {
                    if review { Text(captions ? "02:16" : "0:08") }
                    else { Text(signal.started, style: .timer).monospacedDigit() }
                }.font(Studio.number()).foregroundColor(Studio.secondary).fixedSize()
                Button(action: stop) {
                    Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                        .foregroundColor(Studio.onSignal).frame(width: 30, height: 30)
                        .background(Circle().fill(LinearGradient(colors: [Studio.signalLight, Studio.signal],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
                }.buttonStyle(.plain).help("Finish and save").accessibilityLabel("Finish and save")
                GlyphButton("xmark", "Discard", action: cancel)
            }
            RollingLines(text: signal.text.isEmpty ? (captions ? "Waiting for speech…" : hint) : signal.text,
                         captions: captions)
                .equatable()
                .foregroundColor(signal.text.isEmpty ? Studio.secondary : Studio.ink)
        }
    }
}

/// SwiftUI's multiline head truncation keeps the first line and skips the
/// middle. Wrap the bounded preview once per text change and roll whole lines.
private struct RollingLines: View, Equatable {
    let text: String
    let captions: Bool

    var body: some View {
        GeometryReader { geometry in
            let font = NSFont.systemFont(ofSize: captions ? 21 : 15, weight: captions ? .medium : .regular)
            let visible = lines(width: geometry.size.width, font: font)
            VStack(alignment: .leading, spacing: captions ? 4 : 2) {
                ForEach(visible.indices, id: \.self) { i in
                    Text(visible[i]).font(Font(font)).lineLimit(1).minimumScaleFactor(0.94)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(visible.joined(separator: " ")))
        }
    }

    private func lines(width: CGFloat, font: NSFont) -> ArraySlice<String> {
        let paragraph = NSAttributedString(string: text, attributes: [.font: font])
        let typesetter = CTTypesetterCreateWithAttributedString(paragraph)
        var start = 0
        var result: [String] = []
        while start < paragraph.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, max(1, width - 2))
            guard count > 0 else { break }
            let line = (text as NSString).substring(with: NSRange(location: start, length: count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { result.append(line) }
            start += count
        }
        return result.suffix(captions ? 3 : 2)
    }
}
