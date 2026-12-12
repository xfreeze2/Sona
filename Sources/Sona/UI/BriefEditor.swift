import SwiftUI
import SonaCore

struct BriefEditor: View {
    let initial: Brief
    let shared: Bool
    let cancel: () -> Void
    let save: (Brief) -> Void
    @State private var draft: Brief

    init(initial: Brief, shared: Bool, cancel: @escaping () -> Void, save: @escaping (Brief) -> Void) {
        self.initial = initial
        self.shared = shared
        self.cancel = cancel
        self.save = save
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Brief title", text: $draft.title).textFieldStyle(.plain)
                .font(Studio.title(21, .semibold)).padding(.horizontal, 10).frame(height: 39)
                .insetField()
            Editor(text: $draft.summary).frame(height: 70).insetField().accessibilityLabel("Summary")
            entries("Decisions", $draft.decisions)
            entries("Next steps", $draft.actions)
            entries("Questions", $draft.questions)
            Text("One item per line." + (shared ? " Saving changes stops sharing." : ""))
                .font(.caption).foregroundColor(Studio.secondary)
            HStack {
                Button("Save brief") {
                    if let clean = draft.cleaned { save(clean) }
                }
                .buttonStyle(Press(.signal, small: true))
                .disabled(draft.cleaned == nil || draft.cleaned == initial)
                Button("Cancel", action: cancel).buttonStyle(Press(.bare, small: true))
            }
        }
    }

    private func entries(_ title: String, _ values: Binding<[String]>) -> some View {
        let lines = Binding(get: { values.wrappedValue.joined(separator: "\n") },
                            set: { values.wrappedValue = $0.components(separatedBy: "\n") })
        return HStack(alignment: .top, spacing: 10) {
            SmallLabel(title).frame(width: 90, alignment: .leading).padding(.top, 11)
            Editor(text: lines).frame(height: 57).insetField()
                .accessibilityLabel(Text(title))
        }
    }
}
