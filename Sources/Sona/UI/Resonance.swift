import SwiftUI

/// Static linework for the window and the two sides of the welcome mark.
/// It only needs a new path when the size changes.
struct Soundprint: View {
    var crest = false

    var body: some View {
        Canvas { graphics, size in
            let w = size.width, h = size.height
            var lines = Path()
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
            let count = crest ? 23 : 31
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                if crest {
                    lines.move(to: point(0, 0.62 + 0.18 * t))
                    lines.addCurve(to: point(0.51, 0.14 + 0.75 * t),
                                   control1: point(0.22, 0.82 - 0.4 * t), control2: point(0.27, 0.14 + 0.75 * t))
                    lines.addCurve(to: point(1, 0.49 + 0.055 * t),
                                   control1: point(0.74, 0.14 + 0.75 * t), control2: point(0.79, 0.71 - 0.46 * t))
                } else {
                    lines.move(to: point(0, 0.81 - 0.18 * t))
                    lines.addCurve(to: point(0.62, 0.10 + 0.8 * t),
                                   control1: point(0.35, 1.13 - 1.05 * t), control2: point(0.40, 0.10 + 0.8 * t))
                    lines.addCurve(to: point(1.05, 0.40 - 0.77 * t),
                                   control1: point(0.83, 0.10 + 0.8 * t), control2: point(0.91, 0.82 - 0.93 * t))
                }
            }
            let gradient = Gradient(stops: [
                .init(color: Studio.ocean.opacity(0), location: 0),
                .init(color: Studio.ocean.opacity(0.8), location: 0.34),
                .init(color: Studio.tint, location: 0.68),
                .init(color: Studio.iris.opacity(crest ? 0 : 0.80), location: 1)
            ])
            graphics.stroke(lines, with: .linearGradient(gradient, startPoint: .zero, endPoint: point(1, 0)),
                            lineWidth: crest ? 1.05 : 0.8)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct StudioBackdrop: View {
    var engraved: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Studio.canvas
            if !opaque && contrast == .standard {
                RadialGradient(colors: [Studio.tint.opacity(0.095), .clear], center: .topTrailing,
                               startRadius: 10, endRadius: 480)
                RadialGradient(colors: [Studio.ocean.opacity(0.06), .clear], center: .topLeading,
                               startRadius: 0, endRadius: 440)
                if engraved {
                    Soundprint().frame(maxWidth: 710).frame(height: 158).opacity(0.21)
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Signature: View {
    let size: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if contrast == .standard {
                HStack(spacing: size * 0.7) {
                    Soundprint(crest: true)
                    Soundprint(crest: true).rotationEffect(.degrees(180))
                }.opacity(0.45)
                RadialGradient(colors: [Studio.tint.opacity(0.15), .clear], center: .center,
                               startRadius: 0, endRadius: size * 1.25)
            }
            SonaMark(size: size)
                .shadow(color: Studio.tint.opacity(0.22), radius: 8, y: 5)
        }
        .frame(maxWidth: size * 7.6).frame(height: size * 1.65)
        .accessibilityHidden(true)
    }
}

/// A level indicator, not a recording history. Each bar is a different
/// fraction of the current input envelope. Nothing ticks while idle.
struct LevelMark: View, Animatable {
    var strength: CGFloat
    var singleColor: Color?
    var animatableData: CGFloat {
        get { strength }
        set { strength = newValue }
    }

    var body: some View {
        Canvas { graphics, size in
            let fractions: [CGFloat] = [0.24, 0.52, 0.91, 0.64, 0.38, 0.72, 1, 0.47, 0.21]
            let step = size.width / 10
            let width = step * 0.61
            let height = max(0, size.height - width)
            var path = Path()
            for (i, fraction) in fractions.enumerated() {
                let half = 0.5 * height * fraction * min(1, max(0, strength))
                let x = step * CGFloat(i + 1)
                path.move(to: CGPoint(x: x + half * 0.14, y: size.height * 0.5 - half))
                path.addLine(to: CGPoint(x: x - half * 0.14, y: size.height * 0.5 + half + 0.01))
            }
            let spectrum = Gradient(colors: [Studio.ocean, Studio.tint, Studio.iris])
            let ink: GraphicsContext.Shading = singleColor.map { .color($0) }
                ?? .linearGradient(spectrum, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            graphics.stroke(path, with: ink, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }.accessibilityHidden(true)
    }
}

struct LiveLevel: View {
    @ObservedObject var signal: LiveSignal
    @Environment(\.accessibilityReduceMotion) private var still
    var singleColor: Color?

    var body: some View {
        let level = CGFloat(signal.level).squareRoot()
        LevelMark(strength: still ? 0.75 : 0.09 + 0.91 * level, singleColor: singleColor)
            .opacity(still ? 0.56 + 0.44 * level : 1)
            .animation(still ? nil : .linear(duration: 0.065), value: level)
    }
}
