import SwiftUI
import SonaCore

private final class LensHost: NSHostingView<Lens> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class LensPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private var anchor = CGPoint.zero
    private var wasCaptions = false

    init(model: SonaModel) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 388, height: 116),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        if #unavailable(macOS 15) { sharingType = .none }
        let host = LensHost(rootView: Lens(model: model))
        if #available(macOS 13, *) { host.sizingOptions = [] }
        contentView = host
    }

    func reflect(_ model: SonaModel) {
        let phase = model.phase
        let inlinePractice = model.page == .practice && NSApp.isActive && !phase.isTestingControl
        guard phase.showsLens, !model.prefs.presentation, !inlinePractice else {
            if isVisible { orderOut(nil) }
            return
        }
        if !isVisible { anchor = NSEvent.mouseLocation }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        if phase.isListening || phase.canStart { wasCaptions = phase.isCaption }
        let next = LensPlacement.frame(size: phase.lensSize, anchor: anchor, visible: screen.visibleFrame,
                                       captions: wasCaptions)
        let move = isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if move, next != frame {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.19
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.75, 0.22, 1)
                animator().setFrame(next, display: true)
            }
        } else {
            setFrame(next, display: true)
        }
        if !isVisible { orderFrontRegardless() }
    }
}
