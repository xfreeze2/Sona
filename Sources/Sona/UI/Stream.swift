import SwiftUI
import SonaCore

struct Stream: View {
    @ObservedObject var model: SonaModel
    @State private var draft = ""

    private var groups: [(date: Date, notes: [Thought])] {
        let calendar = Calendar.current
        return Dictionary(grouping: model.items, by: { calendar.startOfDay(for: $0.created) })
            .map { ($0.key, $0.value) }.sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Text("Thought Stream").font(Studio.title(35, .bold)).tracking(-1.25)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !model.items.isEmpty || model.composing || !model.search.isEmpty {
                    Button { model.composing.toggle() } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 16, weight: .medium))
                            .frame(width: 11)
                    }.buttonStyle(Press(model.composing ? .accent : .neutral))
                        .help("Write a thought").accessibilityLabel("Write a thought")
                    CaptureButton(model: model)
                }
            }
            .padding(.horizontal, 46).frame(maxWidth: 940, minHeight: 74)
            if let call = model.suggestedCall, model.canRequestCallNotes {
                HStack(spacing: 10) {
                    Image(systemName: "phone.fill").foregroundColor(Studio.positive)
                    Text("\(call.app) call detected").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Take notes…") { model.requestCallNotes(for: call) }.buttonStyle(Press(.ink, small: true))
                    GlyphButton("xmark", "Dismiss this call") { model.endCallTracking(declined: call) }
                }
                .padding(.leading, 17).padding(.trailing, 10).frame(height: 48)
                .background(Studio.shape(14).fill(Studio.positive.opacity(0.09)))
                .padding(.horizontal, 30).padding(.bottom, 5).frame(maxWidth: 940)
            }
            if model.prefs.presentation && model.phase.showsLens {
                Lens(model: model, inline: true)
                    .frame(width: model.phase.lensSize.width, height: model.phase.lensSize.height).padding(.bottom, 10)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 1).id("start")
                        if model.composing { composer }
                        if model.items.isEmpty, !model.composing {
                            if model.search.isEmpty { EmptyStream(model: model) }
                            else { noMatch }
                        }
                        ForEach(groups, id: \.date) { day in
                            dateLabel(day.date)
                            ForEach(day.notes) { item in
                                ThoughtCard(model: model, item: item, isLast: item.id == day.notes.last?.id)
                            }
                        }
                        if model.hasMore {
                            Button("Earlier thoughts") { model.load(more: true) }
                                .buttonStyle(Press()).frame(maxWidth: .infinity).padding(.vertical, 14)
                        }
                    }
                    .padding(.horizontal, 30).padding(.bottom, 30)
                    .frame(maxWidth: 940).frame(maxWidth: .infinity)
                }
                .onChange(of: model.composing) { if $0 { reader.scrollTo("start", anchor: .top) } }
                .onChange(of: model.items.first?.id) { _ in reader.scrollTo("start", anchor: .top) }
            }
            shortcutBar
        }
    }

    private func dateLabel(_ date: Date) -> some View {
        let calendar = Calendar.current
        return HStack(spacing: 10) {
            if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) {
                Text(calendar.isDateInToday(date) ? "Today" : "Yesterday").font(Studio.title(14))
                Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day())).foregroundColor(Studio.quiet)
            } else {
                Text(date.formatted(.dateTime.month(.wide).day().year())).font(Studio.title(14))
            }
            Rectangle().fill(Studio.hairline).frame(height: 0.7).padding(.leading, 4)
        }.padding(.horizontal, 16).frame(height: 46).font(.system(size: 12.5))
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private var shortcutBar: some View {
        HStack(spacing: 18) {
            if model.phase.isTestingControl {
                Label("Testing Control · No audio recorded", systemImage: "keyboard")
                Button("End test", action: model.cancel).buttonStyle(Press(.neutral, small: true))
            } else if model.connected {
                shortcut(["⌃"], "Dictate")
                shortcut(["⌃"], "Proofread", hold: true)
                shortcut(["⌃", "⌃"], "Captions")
                shortcut(["⌃", "⌥"], "Translate")
            } else {
                if model.controlScope == .local { shortcut(["⌃"], "Tap Control in Sona") }
                Button(model.controlAction, action: model.requestControls)
                    .buttonStyle(Press(.accent, small: true)).fixedSize()
                if model.controlScope == .local, model.phase.canStart, !model.phase.ownsEscape {
                    Button("Test Control", action: model.testControl)
                        .buttonStyle(Press(.bare, small: true)).help("Check a tap without recording audio")
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Image(systemName: model.prefs.presentation ? "eye.slash" : "lock")
                Text(model.prefs.presentation ? "Lens hidden" : "Saved on this Mac")
            }.lineLimit(1).fixedSize()
        }
        .foregroundColor(Studio.secondary).font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 30).frame(maxWidth: 940, minHeight: 52).frame(maxWidth: .infinity)
        .background(Studio.paper.opacity(0.55))
        .overlay(Rectangle().fill(Studio.hairline).frame(height: 0.7), alignment: .top)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Write a thought", systemImage: "square.and.pencil").font(Studio.title(14))
            Editor(text: $draft, focus: true).frame(height: 102).insetField()
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("What’s on your mind?").font(.system(size: 15)).foregroundColor(Studio.quiet)
                            .padding(.horizontal, 12).padding(.top, 9).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("New thought")
            HStack {
                Button("Save thought") {
                    if model.save(Thought(kind: .idea, text: draft.trimmingCharacters(in: .whitespacesAndNewlines))) {
                        draft = ""
                        model.composing = false
                    }
                }.buttonStyle(Press(.signal, small: true)).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Cancel") { model.composing = false }.buttonStyle(Press(.bare, small: true))
                Spacer()
                Text("⌘ Return to save").font(.caption).foregroundColor(Studio.quiet)
            }
        }.padding(19).sheetSurface().padding(.top, 8).padding(.bottom, 4)
    }

    private var noMatch: some View {
        VStack(spacing: 14) {
            StudioGlyph(symbol: "magnifyingglass", color: Studio.tint, size: 52)
            Text("No matching thoughts").font(Studio.title(24)).tracking(-0.5)
            Button("Clear search") {
                model.searchFocus = false
                model.search = ""
            }.buttonStyle(Press(.neutral, small: true))
        }.frame(maxWidth: .infinity).padding(.top, 105)
    }

    private func shortcut(_ keys: [String], _ title: String, hold: Bool = false) -> some View {
        HStack(spacing: 3) {
            if hold { Text("Hold").padding(.trailing, 2) }
            ForEach(keys.indices, id: \.self) { i in Keycap(value: keys[i]) }
            Text(title).padding(.leading, 3)
        }.lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
}

private struct CaptureButton: View {
    @ObservedObject var model: SonaModel

    var body: some View {
        let active = model.phase.isListening
        Button {
            if active { model.stop() } else { model.speak(.idea) }
        } label: {
            HStack(spacing: 9) {
                if active {
                    LiveLevel(signal: model.signal, singleColor: Studio.onSignal).frame(width: 26, height: 19)
                    Image(systemName: "stop.fill").font(.system(size: 11))
                } else {
                    Image(systemName: "waveform").font(.system(size: 16, weight: .semibold))
                }
                Text(active ? "Finish" : "New thought")
                if model.controlScope != .off {
                    Text("⌃").font(.system(size: 14, weight: .semibold)).offset(y: 2)
                        .frame(width: 20, height: 20).background(Studio.shape(6).fill(Studio.onSignal.opacity(0.14)))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(Press(.signal))
        .disabled(!model.phase.canStart && !active)
        .accessibilityLabel(active ? "Finish and save" : "Speak a new thought")
        .help(active ? "Finish and save" : "Speak a new thought  ⌘N")
    }
}

private struct EmptyStream: View {
    @ObservedObject var model: SonaModel
    var body: some View {
        VStack(spacing: 12) {
            Signature(size: 82)
            Text("What’s on your mind?").font(Studio.title(28)).tracking(-0.75)
            Text(model.controlScope != .off ? "Tap Control, say a thought, then tap again." :
                    "Start with a sentence. Your thoughts will collect here.")
                .font(.system(size: 15)).foregroundColor(Studio.secondary)
            HStack(spacing: 10) {
                CaptureButton(model: model)
                Button("Write instead") { model.composing = true }.buttonStyle(Press(.neutral))
            }.padding(.top, 10)
        }.padding(.vertical, 42).frame(maxWidth: .infinity)
    }
}
