import AppKit
import SwiftUI

/// A listening shell with the tapered tail of a closing quotation mark.
/// The opening belongs to the silhouette, including in the menu template.
enum SonaGlyph {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static func color(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: alpha)
    }

    static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // On the 100-unit artboard only the inside opens up at small sizes.
    private static func shell(compact: Bool) -> CGPath {
        let lip: CGFloat = compact ? 63 : 66.5
        let crown: CGFloat = compact ? 22 : 25
        let wall: CGFloat = compact ? 72 : 69.5
        let path = CGMutablePath()
        path.move(to: point(16, 94.5))
        path.addCurve(to: point(96, 39.5), control1: point(55, 94.5), control2: point(96, 72))
        path.addCurve(to: point(56.5, 4.5), control1: point(96, 17.6), control2: point(78.9, 4.5))
        path.addCurve(to: point(4, 47), control1: point(27, 4.5), control2: point(4, 25.6))
        path.addCurve(to: point(21.4, lip), control1: point(4, 57.8), control2: point(10.4, lip))
        path.addCurve(to: point(40.4, 46), control1: point(32.9, lip), control2: point(36.8, 57))
        path.addCurve(to: point(60.4, crown), control1: point(44.4, 33.8), control2: point(51.5, crown))
        path.addCurve(to: point(wall, 34.5), control1: point(66.4, crown), control2: point(wall, crown + 3.9))
        path.addCurve(to: point(13.2, 83.8), control1: point(wall, 51.2), control2: point(46, 71.7))
        path.addCurve(to: point(16, 94.5), control1: point(5.2, 86.8), control2: point(8.5, 94.5))
        path.closeSubpath()
        return path
    }

    private static let full = shell(compact: false)
    private static let small = shell(compact: true)

    // A single turning edge separates the convex back from the concave face.
    private static let inside: CGPath = {
        let path = CGMutablePath()
        path.move(to: point(3, 55))
        path.addCurve(to: point(34, 34.7), control1: point(15, 73), control2: point(24.9, 49.4))
        path.addCurve(to: point(74.5, 16.9), control1: point(46, 15.3), control2: point(62.5, 9.7))
        path.addCurve(to: point(83, 39.4), control1: point(81.2, 20.9), control2: point(84.4, 28.5))
        path.addCurve(to: point(6, 89.4), control1: point(79.6, 65), control2: point(45.2, 84.1))
        path.closeSubpath()
        return path
    }()

    private struct Finish {
        let back, hollow, compactBack, compactHollow: CGGradient
        let reflection, shoulder, tip, shade: CGGradient

        init(pearl: Bool) {
            func tint(_ light: UInt32, _ deep: UInt32) -> CGColor { color(pearl ? light : deep) }
            func soft(_ value: UInt32, _ strength: CGFloat) -> CGGradient {
                gradient([(0, color(value, strength)), (1, color(value, 0))])
            }
            back = gradient([
                (0, tint(0xffffff, 0x20b5f5)), (0.24, tint(0xf2faff, 0x1686f3)),
                (0.44, tint(0xd6eeff, 0x0564ee)), (0.65, tint(0xb2cdf2, 0x2143c9)),
                (0.85, tint(0x91a3d9, 0x2923a6)), (1, tint(0x536598, 0x121660))
            ])
            hollow = gradient([
                (0, tint(0x193679, 0x061245)), (0.2, tint(0x4076ba, 0x092183)),
                (0.4, tint(0x7aaef5, 0x1535c3)), (0.54, tint(0xc0e5ff, 0x0967f2)),
                (0.68, tint(0xf6ffff, 0x14a5f8)), (0.85, tint(0xd3f1ff, 0x2cb3fc)),
                (1, tint(0x9ebfff, 0x465cf4))
            ])
            compactBack = gradient([(0, tint(0xffffff, 0x007ad7)), (1, tint(0xa7c8ff, 0x2426ad))])
            compactHollow = gradient([(0, tint(0x80aaeb, 0x152e96)), (1, tint(0xf2ffff, 0x007ceb))])
            reflection = soft(0xffffff, pearl ? 0.96 : 0.38)
            shoulder = soft(pearl ? 0xffebfb : 0x7154fa, 0.79)
            tip = soft(pearl ? 0x8beeff : 0x298fff, 0.9)
            shade = soft(pearl ? 0x7384d5 : 0x4b3ce9, 0.74)
        }
    }

    private static let pearl = Finish(pearl: true)
    private static let sapphire = Finish(pearl: false)
    private static let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    private static let glint = gradient([
        (0, color(0xffffff, 0.93)), (0.4, color(0xffffff, 0.48)),
        (0.8, color(0xffffff, 0.16)), (1, color(0xffffff, 0.6))
    ])

    static let menuIcon = image(size: NSSize(width: 21, height: 19), dark: false, compact: true, template: true)

    // Let AppKit render at the backing scale before SwiftUI applies the
    // view's shadow. In particular, the inset masks must stay in this image.
    static func image(size: CGSize, dark: Bool, compact: Bool, template: Bool = false) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: cg, size: size, dark: dark, compact: compact, template: template)
            return true
        }
        image.isTemplate = template
        return image
    }

    static func draw(in cg: CGContext, size: CGSize, dark: Bool, compact: Bool, template: Bool = false) {
        cg.saveGState()
        defer { cg.restoreGState() }
        let scale = min(size.width, size.height) / (template ? 106 : 100)
        cg.translateBy(x: size.width / 2, y: size.height / 2)
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -50, y: -49)
        let outline = compact ? small : full
        cg.addPath(outline)
        if template {
            cg.setFillColor(CGColor(gray: 0, alpha: 1))
            cg.fillPath()
            return
        }
        cg.clip()
        let finish = dark ? pearl : sapphire
        if compact {
            cg.drawLinearGradient(finish.compactBack, start: point(23, 10), end: point(76, 81), options: extend)
            cg.addPath(inside)
            cg.clip()
            cg.drawLinearGradient(finish.compactHollow, start: point(32, 30), end: point(62, 68), options: extend)
            return
        }

        func light(_ paint: CGGradient, at center: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ degrees: CGFloat) {
            cg.saveGState()
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: degrees * .pi / 180)
            cg.scaleBy(x: rx, y: ry)
            cg.drawRadialGradient(paint, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1,
                                  options: .drawsAfterEndLocation)
            cg.restoreGState()
        }

        // Inset shadows use the inverse silhouette. Quartz measures blur in
        // device pixels even when the artwork is scaled to a few points.
        let unit = hypot(cg.ctm.a, cg.ctm.b)
        func inset(_ path: CGPath, _ x: CGFloat, _ y: CGFloat, _ blur: CGFloat, _ ink: CGColor) {
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: x * unit, height: -y * unit), blur: blur * unit, color: ink)
            cg.addRect(CGRect(x: -30, y: -30, width: 160, height: 160))
            cg.addPath(path)
            cg.setFillColor(ink.copy(alpha: 1) ?? ink)
            cg.fillPath(using: .evenOdd)
            cg.restoreGState()
        }

        light(finish.back, at: point(29, 24), 73, 67, -35)
        light(finish.reflection, at: point(19, 36), 22, 10, -56)
        light(finish.reflection, at: point(63, 8), 31, 22, 10)
        light(finish.shoulder, at: point(73, 64), 40, 20, -50)
        light(finish.tip, at: point(29, 90), 31, 9, -14)
        inset(outline, -2, -3.2, 8, color(0x0d2163, 0.4))
        inset(outline, 1.3, 1.6, 2.5, color(0xffffff, dark ? 0.88 : 0.39))

        cg.saveGState()
        cg.addPath(inside)
        cg.clip()
        cg.drawLinearGradient(finish.hollow, start: point(28, 28), end: point(69, 65), options: extend)
        light(finish.shade, at: point(56, 17), 31, 17, -34)
        light(finish.reflection, at: point(25, 65), 14, 8, -38)
        inset(inside, 0.8, 1, 3, color(0x072462, 0.35))
        cg.restoreGState()

        for (edge, width) in [(inside, 0.45), (outline, 0.8)] {
            cg.saveGState()
            cg.addPath(edge)
            cg.setLineWidth(CGFloat(width))
            cg.replacePathWithStrokedPath()
            cg.clip()
            cg.drawLinearGradient(glint, start: point(20, 12), end: point(69, 77), options: extend)
            cg.restoreGState()
        }
    }
}

struct SonaMark: View {
    @Environment(\.colorScheme) private var appearance
    var size: CGFloat

    var body: some View {
        let dimensions = CGSize(width: size, height: size)
        Image(nsImage: SonaGlyph.image(size: dimensions, dark: appearance == .dark, compact: size < 29))
            .frame(width: size, height: size)
            .background {
                // The mid-size mark sits over the live level. Keep the
                // central sample from filling the opening while it moves.
                if (29..<60).contains(size) { Circle().fill(Studio.canvas) }
            }
            .accessibilityHidden(true)
    }
}
