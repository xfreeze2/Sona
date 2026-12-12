import ApplicationServices
import Foundation
import SonaCore

extension ReadingFocus {
    private struct Branch {
        let node: AXUIElement
        let depth: Int
        let clip: CGRect
        let primary: Bool
    }

    /// nil vetoes OCR too (protected content); an empty result is an AX miss.
    func visibleText() -> [ReadingBlock]? {
        let ax = ReadingAX(milliseconds: 420, requests: 440)
        let surface = self.surface
        let chat = surface == .conversation
        let metadata = ReadingRole.attributes + [kAXPositionAttribute, kAXSizeAttribute]
        var stack = [Branch(node: window, depth: 0, clip: frame, primary: false)]
        var seen = Set<AXUIElement>()
        var blocks: [ReadingBlock] = []

        while ax.available, seen.count < 170, blocks.count < 80, let item = stack.popLast() {
            let node = item.node
            guard seen.insert(node).inserted, let info = ax.attributes(node, metadata),
                  let role = ReadingRole(info) else { continue }
            guard !role.secure else { return nil }
            guard !role.isChrome else { continue }
            let box = ReadingAX.frame(info[4], info[5])
            var clip = item.clip
            var primary = item.primary
            if let box {
                guard clip.intersects(box) else { continue }
                let left = (box.minX - frame.minX) / frame.width
                let right = (box.maxX - frame.minX) / frame.width
                if box.height > frame.height * 0.32 {
                    if right < 0.43 || left > 0.73 { continue }
                    if chat && left >= 0.12 && left <= 0.55 && right >= 0.76 {
                        primary = true
                        clip = clip.intersection(box)
                    }
                }
                if ["AXScrollArea", "AXWebArea", "AXTable", "AXList"].contains(role.name) {
                    clip = clip.intersection(box)
                }
            }
            if !chat, role.name == "AXWebArea" || role.subrole == "AXLandmarkMain" {
                primary = true
            }

            switch role.name {
            case "AXTextArea":
                // Never fetch an editor's entire AXValue. Bound the read to
                // the exposed visible range and omit chat composers altogether.
                guard !chat, let box else { continue }
                let visible = box.intersection(clip)
                guard visible.width >= frame.width * 0.35, visible.height >= 60,
                      ReadingBody.includes(visible, in: frame, surface: surface, primary: true),
                      let ranges = ax.attributes(node, [kAXVisibleCharacterRangeAttribute]),
                      var range = ReadingAX.range(ranges[0]) else { continue }
                range.length = min(range.length, ReadingEvidence.textLimit)
                if let text = ax.text(node, in: range) {
                    blocks.append(ReadingBlock(text, frame: visible, inPrimaryPane: true))
                }
            case "AXStaticText":
                guard let box, clip.insetBy(dx: -2, dy: -2).contains(box),
                      ReadingBody.includes(box, in: frame, surface: surface, primary: primary),
                      let values = ax.attributes(node, [kAXValueAttribute, kAXTitleAttribute]),
                      let text = values.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }),
                      text.utf16.count <= ReadingEvidence.textLimit else { continue }
                blocks.append(ReadingBlock(text, frame: box, inPrimaryPane: primary))
            case "AXTextField", "AXComboBox", "AXButton", "AXCheckBox", "AXRadioButton", "AXMenuButton",
                 "AXPopUpButton", "AXLink", "AXImage", "AXSlider", "AXProgressIndicator", "AXHeading":
                continue
            default:
                guard item.depth < 16 else { continue }
                let children = ax.children(node, tail: chat)
                // Some native chat clients expose an individual bubble only
                // as a leaf group's accessibility description.
                if chat, children.isEmpty, ["AXGroup", "AXRow", "AXCell"].contains(role.name),
                   let box, box.height < frame.height * 0.35, clip.contains(box),
                   ReadingBody.includes(box, in: frame, surface: surface, primary: primary),
                   let values = ax.attributes(node, [kAXDescriptionAttribute]),
                   let text = values[0] as? String, text.utf16.count <= ReadingEvidence.textLimit {
                    blocks.append(ReadingBlock(text, frame: box, inPrimaryPane: primary))
                }
                // Stack order: recent messages/right pane first, document start first.
                for child in chat ? children : Array(children.reversed()) {
                    stack.append(Branch(node: child, depth: item.depth + 1, clip: clip, primary: primary))
                }
            }
        }
        return blocks
    }
}
