import CoreGraphics
import Foundation

public enum ReadingSurface: Sendable {
    case conversation, browser, document
}

/// Coordinates are in screen points, top left first, for both AX and Vision.
public struct ReadingBlock: Sendable {
    public let text: String
    public let frame: CGRect
    public let inPrimaryPane: Bool
    let isOCRLine: Bool

    public init(_ text: String, frame: CGRect, inPrimaryPane: Bool = false, isOCRLine: Bool = false) {
        self.text = text
        self.frame = frame
        self.inPrimaryPane = inPrimaryPane
        self.isOCRLine = isOCRLine
    }
}

public enum ReadingBody {
    /// Choose a pane before considering language. A foreign chat preview or
    /// advertisement must not win just because the actual body is native.
    public static func paragraphs(_ blocks: [ReadingBlock], in window: CGRect,
                                  surface: ReadingSurface) -> [String] {
        let eligible = blocks.filter { includes($0.frame, in: window, surface: surface, primary: $0.inPrimaryPane) }
        let primary = eligible.filter(\.inPrimaryPane)
        let ordered = (primary.isEmpty ? eligible : primary).filter {
            ReadingEvidence.readable($0.text, fragment: true)
        }.sorted {
            if $0.frame.minY == $1.frame.minY { return $0.frame.minX < $1.frame.minX }
            return $0.frame.minY < $1.frame.minY
        }
        var paragraphs: [String] = []
        var previous: ReadingBlock?
        for block in ordered {
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = previous {
                if last.text == block.text, last.frame.intersects(block.frame) { continue }
                // OCR can split a wrapped sentence over several aligned lines.
                let gap = block.frame.minY - last.frame.maxY
                if last.isOCRLine, block.isOCRLine, gap >= -2, gap <= min(9, last.frame.height * 0.55),
                   abs(last.frame.minX - block.frame.minX) < 14,
                   !".?!。！？".contains(paragraphs.last?.last ?? ".") {
                    paragraphs[paragraphs.count - 1] += " " + text
                    previous = block
                    continue
                }
            }
            paragraphs.append(text)
            previous = block
        }
        return paragraphs.filter { ReadingEvidence.readable($0) }
    }

    public static func includes(_ box: CGRect, in window: CGRect, surface: ReadingSurface,
                                primary: Bool) -> Bool {
        guard !window.isEmpty, !box.isEmpty,
              window.insetBy(dx: -2, dy: -2).contains(box) else { return false }
        let top = box.minY - window.minY
        let left = box.minX - window.minX
        let right = box.maxX - window.minX
        switch surface {
        case .conversation:
            guard top >= 56, box.maxY <= window.maxY - 54 else { return false }
            if primary { return true }
            // Without a known message container, insist on evidence that text
            // starts beyond the contacts column and extends into the chat.
            return left >= min(window.width * 0.30, max(220, window.width * 0.18))
                && right >= min(window.width * 0.50, max(340, window.width * 0.35))
        case .browser, .document:
            guard top >= (surface == .browser && !primary ? 92 : 24) else { return false }
            return left < window.width * 0.70 && right > window.width * 0.30
        }
    }
}
