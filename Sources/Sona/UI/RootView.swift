import SwiftUI
import SonaCore

struct RootView: View {
    @ObservedObject var model: SonaModel
    @Environment(\.accessibilityReduceMotion) private var still
    @FocusState private var searchActive: Bool

    private var searching: Bool {
        model.page == .stream && (model.searchFocus || !model.search.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            switch model.page {
            case .stream: Stream(model: model)
            case .settings: SonaSettings(model: model)
            default: Onboarding(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioBackdrop(engraved: model.page == .stream || model.page == .settings))
        .foregroundColor(Studio.ink)
        .accentColor(Studio.tint)
        .overlay(alignment: .bottom) {
            if let message = model.banner {
                HStack(spacing: 10) {
                    Text(message).font(.system(size: 12.5, weight: .medium)).lineLimit(3)
                    Button { model.banner = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    }.buttonStyle(.plain).accessibilityLabel("Dismiss")
                }
                .foregroundColor(Studio.reverse)
                .padding(.horizontal, 17).padding(.vertical, 12).background(Studio.shape(14).fill(Studio.ink))
                .shadow(color: Studio.shade.opacity(0.20), radius: 10, y: 4)
                .padding(.horizontal, 40).padding(.bottom, model.page == .stream ? 62 : 22)
                .transition(.opacity)
            }
        }
        .animation(still ? nil : .easeInOut(duration: 0.14), value: model.banner)
        .onExitCommand {
            if model.phase.ownsEscape || model.phase.isTestingControl { model.cancel() }
            else if searching { closeSearch() }
            else if model.page == .settings { model.page = .stream }
            else if model.page == .practice { model.page = .welcome }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var titleBar: some View {
        ZStack {
            if searching {
                searchBox
            } else if model.page == .stream || model.page == .settings {
                HStack(spacing: 5) {
                    SonaMark(size: 21)
                    Text("Sona").font(Studio.title(17, .bold)).tracking(-0.52)
                }
            } else {
                setupProgress
            }
            HStack(spacing: 4) {
                Spacer()
                switch model.page {
                case .stream:
                    if !searching {
                        GlyphButton("magnifyingglass", "Search thoughts  ⌘F") { model.searchFocus = true }
                    }
                    GlyphButton("gearshape", "Settings  ⌘,") { model.page = .settings }
                case .settings:
                    Button("Done") { model.page = .stream }.buttonStyle(Press(.ink, small: true))
                        .help("Back to Thought Stream")
                default:
                    Button("Skip setup", action: model.finishSetup).buttonStyle(Press(.bare, small: true))
                }
            }
        }
        .frame(height: 46).padding(.horizontal, 19)
        .animation(still ? nil : .easeOut(duration: 0.16), value: searching)
    }

    private var searchBox: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundColor(Studio.secondary)
            TextField("Search thoughts, briefs or apps", text: $model.search)
                .textFieldStyle(.plain).focused($searchActive)
                .onAppear { searchActive = true }
                .onExitCommand(perform: closeSearch)
            GlyphButton("xmark.circle.fill", "Close search", action: closeSearch)
        }
        .padding(.leading, 13).padding(.trailing, 3)
        .frame(maxWidth: 408, minHeight: 33)
        .sheetSurface(radius: 12)
        .overlay(Studio.shape(12).strokeBorder(Studio.tint.opacity(searchActive ? 0.52 : 0), lineWidth: 1.3))
    }

    private func closeSearch() {
        model.searchFocus = false
        model.search = ""
    }

    private var setupProgress: some View {
        let step = model.page == .practice ? 1 : (model.page == .connect ? 2 : 0)
        return HStack(spacing: 5) {
            ForEach(0..<3) { index in
                Capsule().fill(index <= step ? Studio.tint : Studio.hairline)
                    .frame(width: index == step ? 28 : 12, height: 4)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Step \(step + 1) of 3")
            .animation(still ? nil : .easeOut(duration: 0.2), value: step)
    }
}
