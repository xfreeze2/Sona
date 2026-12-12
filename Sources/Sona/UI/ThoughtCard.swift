import SwiftUI
import SonaCore

extension ThoughtKind {
    var label: String {
        switch self {
        case .idea: return "Thought"
        case .dictation: return "Dictation"
        case .translation: return "Translation"
        case .proofread: return "Proofread"
        case .captions: return "Captions"
        case .call: return "Call notes"
        }
    }

    var glyph: String {
        switch self {
        case .idea: return "waveform"
        case .dictation: return "mic.fill"
        case .translation: return "character.bubble"
        case .proofread: return "checkmark.circle"
        case .captions: return "captions.bubble"
        case .call: return "phone.fill"
        }
    }

    var color: Color {
        switch self {
        case .idea: return Studio.tint
        case .translation: return Studio.ocean
        case .call, .proofread: return Studio.positive
        case .dictation, .captions: return Studio.iris
        }
    }
}

private struct BriefView: View {
    let brief: Brief

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(brief.title).font(Studio.title(24)).tracking(-0.6)
            Text(brief.summary).font(.system(size: 15)).lineSpacing(4)
            if !brief.decisions.isEmpty || !brief.actions.isEmpty || !brief.questions.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    list("Decisions", symbol: "checkmark.circle", color: Studio.positive, items: brief.decisions)
                    list("Next steps", symbol: "arrow.right.circle", color: Studio.tint, items: brief.actions)
                    list("Open questions", symbol: "questionmark.circle", color: Studio.iris, items: brief.questions)
                }
                .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                .background(Studio.shape(13).fill(Studio.well.opacity(0.8)))
                .padding(.top, 5)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func list(_ title: String, symbol: String, color: Color, items: [String]) -> some View {
        if !items.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundColor(color)
                    Text(title)
                }.font(.system(size: 12.5, weight: .semibold)).frame(width: 126, alignment: .leading)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(items.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if items.count > 1 { Text("•").foregroundColor(Studio.quiet) }
                            Text(items[index]).lineSpacing(3)
                        }.font(.system(size: 14))
                    }
                }
            }
        }
    }
}

struct ThoughtCard: View {
    @ObservedObject var model: SonaModel
    let item: Thought
    let isLast: Bool
    private enum Confirmation { case share, trash }
    @State private var hovering = false
    @State private var confirming: Confirmation?
    @State private var editing = false
    @State private var editingBrief = false
    @State private var draft = ""
    @State private var showSource = false
    @State private var showTranscript = false
    @Environment(\.accessibilityReduceMotion) private var still

    private var expanded: Bool { model.expanded == item.id || editing || editingBrief || confirming != nil }
    private var hasTranscript: Bool { !item.turns.isEmpty }
    private var writingBrief: Bool { model.makingBrief == item.id }
    private var briefAction: String {
        if writingBrief { return "Cancel brief" }
        if model.writer.issue != nil { return "Set up AI briefs…" }
        let action = item.brief == nil ? "Make brief" : "Generate new brief"
        return "\(action) with \(model.prefs.writing.name)"
    }

    private var heading: String {
        if item.kind == .translation, let code = item.language {
            return "\(Preferences.languageName(code)) → \(Preferences.languageName(item.translatedTo ?? model.prefs.language))"
        }
        if item.kind == .idea { return item.duration == nil ? "Written thought" : "Voice note" }
        return item.kind.label
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: expanded ? 12 : 4) {
            header
            if editing {
                composer
            } else if editingBrief, let brief = item.brief {
                BriefEditor(initial: brief, shared: item.shared, cancel: { editingBrief = false }) { replacement in
                    var updated = item
                    updated.attach(replacement)
                    if model.save(updated, new: false) { editingBrief = false }
                }
            } else {
                if expanded, let brief = item.brief {
                    BriefView(brief: brief).textSelection(.enabled)
                    revealText
                } else {
                    excerpt
                }
                if expanded {
                    if showSource, let source = item.original {
                        VStack(alignment: .leading, spacing: 5) {
                            SmallLabel("Original")
                            Text(source).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                                .foregroundColor(Studio.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 13).padding(.vertical, 3)
                        .overlay(Capsule().fill(item.kind.color.opacity(0.45)).frame(width: 2), alignment: .leading)
                    }
                    if let confirming { confirmation(confirming) }
                    else { footer }
                }
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: toggle) {
                StudioGlyph(symbol: item.kind == .idea && item.duration == nil ? "pencil" : item.kind.glyph,
                            color: item.kind.color)
            }.buttonStyle(.plain).disabled(editing || editingBrief)
                .accessibilityLabel(Text("\(expanded ? "Collapse" : "Expand") \(heading)"))
            contents
        }
        .foregroundColor(Studio.ink)
        .padding(.leading, 17).padding(.trailing, 15)
        .padding(.top, expanded ? 17 : 15).padding(.bottom, expanded ? 17 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface)
        .contentShape(Studio.shape(20))
        .onHover { hovering = $0 }
        .padding(.vertical, expanded ? 4 : 0)
        .animation(still ? nil : .easeOut(duration: 0.18), value: expanded)
        #if DEBUG
        .onAppear {
            guard model.review, expanded else { return }
            switch model.reviewDetail {
            case "edit": edit()
            case "brief-edit": editingBrief = true
            case "transcript": showTranscript = true
            case "original": showSource = true
            case "sharing": confirming = .share
            case "remove": confirming = .trash
            default: break
            }
        }
        #endif
    }

    @ViewBuilder private var surface: some View {
        let shape = Studio.shape(20)
        if expanded {
            let accent = item.kind.color
            shape.fill(Studio.paper)
                .overlay(shape.fill(RadialGradient(colors: [accent.opacity(0.085), .clear],
                                                   center: .topLeading, startRadius: 0, endRadius: 264)))
                .overlay(shape.strokeBorder(
                    LinearGradient(colors: [accent.opacity(0.38), Studio.edge, Studio.edge],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: Studio.shade.opacity(0.085), radius: 10, y: 4)
        } else {
            shape.fill(Studio.paper.opacity(hovering ? 0.79 : 0))
                .overlay(alignment: .bottom) {
                    if !isLast {
                        Rectangle().fill(Studio.hairline).frame(height: 0.65)
                            .padding(.leading, 66).padding(.trailing, 17)
                    }
                }
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Text(heading).font(.system(size: 13, weight: .semibold)).layoutPriority(1)
                    if !item.origin.isEmpty {
                        Text("·  " + item.origin).foregroundColor(Studio.secondary).truncationMode(.tail)
                    }
                    if let duration = item.duration, duration >= 1 {
                        Text("·  " + Self.time(duration)).monospacedDigit().foregroundColor(Studio.quiet)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(editing || editingBrief)
            if item.shared {
                Label("Shared", systemImage: "link").font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Studio.positive).help("Shared with local MCP clients").padding(.trailing, 8)
            }
            Text(item.created, style: .time).monospacedDigit().foregroundColor(Studio.quiet)
                .fixedSize().padding(.trailing, 6)
            if !editing && !editingBrief {
                ZStack {
                    if expanded || hovering {
                        GlyphButton("doc.on.doc", "Copy text") { model.copy(item.text) }
                    }
                }.frame(width: 30)
                options
                GlyphButton(expanded ? "chevron.up" : "chevron.down", expanded ? "Collapse" : "Expand", action: toggle)
            }
        }
        .lineLimit(1).font(.system(size: 12.5)).frame(height: 28)
    }

    private var options: some View {
        Menu {
            Button("Copy text") { model.copy(item.text) }
            Button("Edit text", action: edit)
            Button("Click to insert") { model.arm(item) }.disabled(!model.phase.canStart)
            if item.original != nil {
                Button(showSource ? "Hide original" : "Show original") {
                    model.expanded = item.id
                    showSource.toggle()
                }
            }
            if let brief = item.brief {
                Button("Edit brief") { editingBrief = true }
                Button("Copy brief as Markdown") { model.copy(brief.markdown) }
                if item.kind == .translation, let code = item.language {
                    Button("Reply in \(Preferences.languageName(code))") { model.reply(to: item) }
                        .disabled(!model.phase.canStart)
                }
            }
            Button(briefAction) { model.makeBrief(item) }
                .disabled(model.makingBrief != nil && !writingBrief)
            Divider()
            Button(item.shared ? "Stop sharing with agents" : "Share with agents…", action: share)
            Divider()
            Button("Delete thought…", role: .destructive) { confirming = .trash }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                .foregroundColor(Studio.secondary).frame(width: 24, height: 26)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Thought actions").help("Thought actions")
    }

    @ViewBuilder private var excerpt: some View {
        if expanded {
            Text(item.text).font(.system(size: 18)).lineSpacing(5).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 18)
        } else {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 5) {
                    if let brief = item.brief {
                        Text(brief.title).font(Studio.title(19)).tracking(-0.35).lineLimit(1)
                    }
                    Text(String((item.brief?.summary ?? item.text).prefix(450)))
                        .font(.system(size: 15)).foregroundColor(item.brief == nil ? Studio.ink : Studio.secondary)
                        .lineSpacing(3).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.trailing, 18).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private var revealText: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { showTranscript.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: showTranscript ? "chevron.down" : "chevron.right").font(.system(size: 9))
                    Text(hasTranscript ? "Transcript · \(item.turns.count) turns" : "Source text")
                }.font(.system(size: 12, weight: .medium)).foregroundColor(Studio.secondary)
            }.buttonStyle(.plain)
            if showTranscript {
                if hasTranscript {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        ForEach(Array(item.turns.enumerated()), id: \.offset) { _, turn in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(Self.time(turn.seconds)).font(Studio.number()).foregroundColor(Studio.quiet)
                                Text(turn.speaker).font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Studio.tint).frame(width: 76, alignment: .leading)
                                Text(turn.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                            }
                        }
                    }
                } else {
                    Text(item.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 12) {
            Rectangle().fill(Studio.hairline).frame(height: 1)
            HStack(spacing: 3) {
                if let brief = item.brief {
                    Button("Copy brief") { model.copy(brief.markdown) }.buttonStyle(Press(.neutral, small: true))
                } else if item.kind == .translation, let code = item.language {
                    Button("Reply in \(Preferences.languageName(code))") { model.reply(to: item) }
                        .buttonStyle(Press(.ink, small: true)).disabled(!model.phase.canStart)
                } else {
                    Button { model.makeBrief(item) } label: {
                        Label(writingBrief ? "Cancel brief" : "Make brief", systemImage: writingBrief ? "xmark.circle" : "doc.text")
                    }.buttonStyle(Press(.neutral, small: true))
                        .help(briefAction)
                        .disabled(model.makingBrief != nil && !writingBrief)
                }
                if item.brief != nil {
                    Button("Edit brief") { editingBrief = true }.buttonStyle(Press(.bare, small: true))
                } else {
                    Button("Edit", action: edit).buttonStyle(Press(.bare, small: true))
                }
                if item.original != nil {
                    Button(showSource ? "Hide original" : "Original") { showSource.toggle() }
                        .buttonStyle(Press(.bare, small: true))
                }
                Spacer(minLength: 0)
                Button(item.shared ? "Stop sharing" : "Share with agents", action: share)
                    .buttonStyle(Press(.bare, small: true))
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            Editor(text: $draft, focus: true).frame(height: 130).insetField()
            if item.shared || item.brief != nil {
                Text("Changing the text clears its brief and stops sharing.").font(.caption).foregroundColor(Studio.secondary)
            }
            HStack {
                Button("Save changes") {
                    var saved = item
                    saved.edit(draft)
                    if model.save(saved, new: false) { editing = false }
                }.buttonStyle(Press(.ink, small: true))
                    .disabled(draft == item.text || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { editing = false }.buttonStyle(Press(.bare, small: true))
            }
        }
    }

    private func confirmation(_ kind: Confirmation) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(kind == .share ?
                 "Local MCP clients will be able to read this text and brief. They can pass it to their own models. Your original stays private." :
                 "Delete this thought and its brief from this Mac? This can’t be undone.")
                .font(.system(size: 13)).foregroundColor(Studio.secondary).lineSpacing(3)
            HStack {
                Button(kind == .share ? "Share this thought" : "Delete") {
                    if kind == .share { model.setSharing(true, for: item) }
                    else { model.delete(item) }
                    confirming = nil
                }.buttonStyle(Press(.signal, small: true))
                Button("Cancel") { confirming = nil }.buttonStyle(Press(.bare, small: true))
            }
        }
    }

    private func share() {
        if item.shared { model.setSharing(false, for: item) } else { confirming = .share }
    }

    private func toggle() {
        confirming = nil
        model.expanded = model.expanded == item.id ? nil : item.id
    }

    private func edit() {
        draft = item.text
        model.expanded = item.id
        confirming = nil
        editing = true
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let n = max(0, Int(seconds))
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}
