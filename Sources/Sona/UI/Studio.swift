import SwiftUI

enum Studio {
    private static func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    static let canvas = tone(0xf5f7fb, 0x0f1118)
    static let paper = tone(0xffffff, 0x1a1e28)
    static let raised = tone(0xffffff, 0x2b303d)
    static let well = tone(0xf1f4fa, 0x11151e)
    static let ink = tone(0x131b2c, 0xf3f6ff)
    static let secondary = tone(0x505d73, 0xb2bdd2)
    static let quiet = tone(0x626f83, 0x96a3b9)
    static let hairline = ink.opacity(0.105)
    static let edge = tone(0xe1e6ef, 0x303643)
    static let tint = tone(0x2355ce, 0x8fb8ff)
    static let ocean = tone(0x007a92, 0x65d8e9)
    static let iris = tone(0x6943c4, 0xbcaaff)
    static let positive = tone(0x097256, 0x6eddb5)
    static let alert = tone(0xb83149, 0xff91a0)
    static let signal = tone(0x2553d7, 0x93baff)
    static let signalLight = tone(0x3378f5, 0xb3e6ff)
    static let onSignal = tone(0xffffff, 0x091836)
    static let reverse = tone(0xffffff, 0x131b2c)
    static let shade = tone(0x253f70, 0x01030a)

    static func title(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }

    static func number(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }

    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

struct Press: ButtonStyle {
    enum Tone { case signal, ink, neutral, accent, bare, destructive }
    var tone: Tone = .neutral
    var small = false

    init(_ tone: Tone = .neutral, small: Bool = false) {
        self.tone = tone
        self.small = small
    }

    func makeBody(configuration: Configuration) -> some View {
        PressFace(label: configuration.label, down: configuration.isPressed, tone: tone, small: small)
    }

    private struct PressFace: View {
        @Environment(\.isEnabled) var enabled
        @Environment(\.accessibilityReduceMotion) var still
        @State private var over = false
        let label: ButtonStyleConfiguration.Label
        let down: Bool
        let tone: Tone
        let small: Bool

        var text: Color {
            switch tone {
            case .signal: return Studio.onSignal
            case .ink: return Studio.reverse
            case .accent: return Studio.tint
            case .destructive: return Studio.alert
            case .bare: return over ? Studio.ink : Studio.secondary
            case .neutral: return Studio.ink
            }
        }

        var background: Color {
            switch tone {
            case .signal: return Studio.signal
            case .ink: return Studio.ink
            case .neutral: return Studio.raised
            case .accent, .destructive: return text.opacity(0.10)
            case .bare: return .clear
            }
        }

        var body: some View {
            let shape = Studio.shape(small ? 9 : 14)
            label
                .font(.system(size: small ? 12.5 : 14, weight: tone == .bare ? .medium : .semibold))
                .foregroundColor(text)
                .lineLimit(1)
                .padding(.horizontal, small ? 10 : 16)
                .frame(height: small ? 30 : 41)
                .background {
                    if tone == .signal {
                        shape.fill(LinearGradient(colors: [Studio.signalLight, Studio.signal],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(shape.strokeBorder(.white.opacity(0.19), lineWidth: 1))
                            .shadow(color: Studio.signal.opacity(0.19), radius: 7, y: 3)
                    } else if tone == .neutral {
                        shape.fill(background).overlay(shape.strokeBorder(Studio.hairline, lineWidth: 0.8))
                            .shadow(color: Studio.shade.opacity(0.07), radius: 2, y: 1)
                    } else {
                        shape.fill(background)
                    }
                }
                .overlay(shape.fill(text.opacity(down ? 0.15 : (over && enabled ? 0.075 : 0))))
                .contentShape(shape)
                .scaleEffect(down && !still ? 0.975 : 1)
                .onHover { over = $0 }
                .opacity(enabled ? 1 : 0.44)
                .animation(still ? nil : .easeOut(duration: 0.12), value: down)
                .animation(still ? nil : .easeOut(duration: 0.11), value: over)
        }
    }
}

struct GlyphButton: View {
    let symbol: String
    let name: String
    var action: () -> Void

    init(_ symbol: String, _ name: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.name = name
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 13)
        }
        .buttonStyle(Press(.bare, small: true))
        .help(name)
        .accessibilityLabel(Text(name))
    }
}

struct Keycap: View {
    let value: String
    var body: some View {
        Text(value)
            .font(.system(size: 12, weight: .semibold))
            .offset(y: value == "⌃" ? 2 : 0)
            .padding(.horizontal, 4).frame(minWidth: 22, minHeight: 20)
            .background(Studio.shape(6).fill(Studio.raised))
            .overlay(Studio.shape(6).strokeBorder(Studio.hairline, lineWidth: 0.7))
            .shadow(color: Studio.shade.opacity(0.13), radius: 0.4, y: 1)
            .foregroundColor(Studio.secondary)
            .accessibilityLabel(Text(value == "⌃" ? "Control" : value == "⌥" ? "Option" : value))
    }
}

struct StudioGlyph: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 35

    var body: some View {
        let shape = Studio.shape(size * 0.34)
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundColor(color)
            .frame(width: size, height: size)
            .background(shape.fill(LinearGradient(colors: [color.opacity(0.16), color.opacity(0.07)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(color.opacity(0.12), lineWidth: 0.7))
            .accessibilityHidden(true)
    }
}

struct SmallLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold))
            .tracking(1.0).foregroundColor(Studio.secondary)
    }
}

extension View {
    func sheetSurface(radius: CGFloat = 18) -> some View {
        background(Studio.shape(radius).fill(Studio.paper)
            .shadow(color: Studio.shade.opacity(0.05), radius: 7, y: 3))
            .overlay(Studio.shape(radius).strokeBorder(Studio.edge, lineWidth: 0.8))
    }

    func insetField() -> some View {
        background(Studio.shape(10).fill(Studio.well))
            .overlay(Studio.shape(10).strokeBorder(Studio.hairline, lineWidth: 0.7))
    }
}
