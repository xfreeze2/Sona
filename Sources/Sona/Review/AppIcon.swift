#if DEBUG
import AppKit

enum AppIcon {
    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x.png" : ".png")
                try png(folder.appendingPathComponent(name), pixels: points * scale) { cg in
                    draw(cg, small: points < 128)
                }
            }
        }
        let marks = folder.deletingPathExtension().appendingPathExtension("marks")
        try FileManager.default.createDirectory(at: marks, withIntermediateDirectories: true)
        for theme in ["light", "dark"] {
            try png(marks.appendingPathComponent("Sona-\(theme).png"), pixels: 1024) { cg in
                SonaGlyph.draw(in: cg, size: CGSize(width: 1024, height: 1024), dark: theme == "dark", compact: false)
            }
        }
        guard let data = SonaGlyph.menuIcon.tiffRepresentation else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: marks.appendingPathComponent("Menu.tiff"))
    }

    private static func png(_ file: URL, pixels: Int, paint: (CGContext) -> Void) throws {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let cg = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { throw CocoaError(.fileWriteUnknown) }
        let factor = CGFloat(pixels) / 1024
        cg.translateBy(x: 0, y: CGFloat(pixels))
        cg.scaleBy(x: factor, y: -factor)
        paint(cg)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: file, options: .atomic)
    }

    /// Gently flatten the shoulders into the four straight edges of a Mac tile.
    private static func tile() -> CGPath {
        let shape = CGMutablePath()
        shape.move(to: CGPoint(x: 512, y: 96))
        for corner in 0..<4 {
            let t = CGAffineTransform(translationX: 512, y: 508)
                .rotated(by: .pi / 2 * CGFloat(corner))
            shape.addLine(to: CGPoint(x: 144, y: -412), transform: t)
            shape.addCurve(to: CGPoint(x: 356, y: -356), control1: CGPoint(x: 254, y: -412),
                           control2: CGPoint(x: 315, y: -397), transform: t)
            shape.addCurve(to: CGPoint(x: 412, y: -144), control1: CGPoint(x: 397, y: -315),
                           control2: CGPoint(x: 412, y: -254), transform: t)
        }
        shape.closeSubpath()
        return shape
    }

    private static func draw(_ cg: CGContext, small: Bool) {
        let shape = tile()
        cg.saveGState()
        // Shadow offsets and radii use device pixels, unlike the tile's paths.
        let pixelScale = cg.convertToDeviceSpace(CGSize(width: 1, height: 1)).width
        cg.setShadow(offset: CGSize(width: 0, height: -16 * pixelScale), blur: 30 * pixelScale,
                     color: SonaGlyph.color(0x08152c, 0.3))
        cg.addPath(shape)
        cg.setFillColor(SonaGlyph.color(0x183b9e))
        cg.fillPath()
        cg.restoreGState()
        cg.addPath(shape)
        cg.clip()

        let field = SonaGlyph.gradient([
            (0, SonaGlyph.color(0x3288ef)), (0.38, SonaGlyph.color(0x1961cf)),
            (0.76, SonaGlyph.color(0x163bb1)), (1, SonaGlyph.color(0x232ca1))
        ])
        cg.drawLinearGradient(field, start: CGPoint(x: 342, y: 84), end: CGPoint(x: 615, y: 917),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ tint: UInt32, _ amount: CGFloat) {
            let center = CGPoint(x: x, y: y)
            let gradient = SonaGlyph.gradient([(0, SonaGlyph.color(tint, amount)), (1, SonaGlyph.color(tint, 0))])
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                  endCenter: center, endRadius: radius, options: [])
        }
        glow(130, 120, 576, 0x80ebff, 0.43)
        glow(831, 901, 658, 0x6846f5, 0.4)
        if !small {
            cg.saveGState()
            cg.addPath(shape)
            cg.setLineWidth(10)
            cg.replacePathWithStrokedPath()
            cg.clip()
            let rim = SonaGlyph.gradient([
                (0, SonaGlyph.color(0xffffff, 0.85)), (0.2, SonaGlyph.color(0xffffff, 0.28)),
                (0.55, SonaGlyph.color(0xffffff, 0.06)), (1, SonaGlyph.color(0x9bc8ff, 0.36))
            ])
            cg.drawLinearGradient(rim, start: CGPoint(x: 375, y: 96), end: CGPoint(x: 639, y: 920),
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cg.restoreGState()
        }
        // Cast the assembled shell once, so its inset face casts no shadow of its own.
        let width: CGFloat = small ? 728 : 668
        cg.translateBy(x: 512 - width / 2, y: 512 - width / 2)
        cg.setShadow(offset: CGSize(width: 9 * pixelScale, height: -27 * pixelScale), blur: 39 * pixelScale,
                     color: SonaGlyph.color(0x001641, 0.48))
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        if !small {
            cg.setShadow(offset: CGSize(width: 3 * pixelScale, height: -8 * pixelScale), blur: 9 * pixelScale,
                         color: SonaGlyph.color(0x071845, 0.56))
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        SonaGlyph.draw(in: cg, size: CGSize(width: width, height: width), dark: true, compact: small)
        if !small { cg.endTransparencyLayer() }
        cg.endTransparencyLayer()
    }
}
#endif
