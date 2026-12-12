import Foundation

public enum LensPlacement {
    /// Inputs and output are AppKit screen points, including negative display origins.
    public static func frame(size: CGSize, anchor: CGPoint, visible: CGRect, captions: Bool) -> CGRect {
        let safe = visible.insetBy(dx: 12, dy: 12)
        let width = min(size.width, max(1, safe.width))
        let height = min(size.height, max(1, safe.height))
        let left = captions ? safe.midX - width / 2 : anchor.x + 16
        var bottom = captions ? safe.minY + 34 : anchor.y - height - 18
        if !captions, bottom < safe.minY { bottom = anchor.y + 22 }
        let x = min(max(safe.minX, left), safe.maxX - width)
        let y = min(max(safe.minY, bottom), safe.maxY - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}
