import SwiftUI

/// Monterey's TextEditor cannot hide the scroll background. Use the underlying
/// native text system for undo, selection, spelling and input methods.
struct Editor: NSViewRepresentable {
    @Binding var text: String
    var monospaced = false
    var focus = false

    final class Coordinator: NSObject, NSTextViewDelegate {
        var value: Binding<String>
        init(_ value: Binding<String>) { self.value = value }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            value.wrappedValue = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        if let view = scroll.documentView as? NSTextView {
            view.isRichText = false
            view.drawsBackground = false
            view.textContainerInset = NSSize(width: 6, height: 9)
            view.font = monospaced ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 15)
            view.textColor = .labelColor
            view.allowsUndo = true
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = !monospaced
            view.string = text
            view.delegate = context.coordinator
            if focus {
                DispatchQueue.main.async { [weak view] in view?.window?.makeFirstResponder(view) }
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.value = $text
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }
}
