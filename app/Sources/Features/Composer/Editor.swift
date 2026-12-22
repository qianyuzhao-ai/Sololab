import SwiftUI

struct Editor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let submit: () -> Void

    final class Delegate: NSObject, NSTextViewDelegate {
        var owner: Editor
        init(_ owner: Editor) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner.text = view.string
        }
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !view.hasMarkedText() else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                view.insertNewlineIgnoringFieldEditor(nil)
            } else {
                owner.submit()
            }
            return true
        }
    }

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let view = NSTextView()
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.textContainer?.lineFragmentPadding = 0
        view.font = DS.Typography.editorNSFont
        view.textColor = DS.Color.editorNSTextColor
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        scroll.documentView = view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text && !view.hasMarkedText() { view.string = text }
        DispatchQueue.main.async {
            guard let container = view.textContainer, let layout = view.layoutManager else { return }
            layout.ensureLayout(for: container)
            let used = max(layout.usedRect(for: container).height, layout.extraLineFragmentRect.maxY)
            let next = min(DS.Size.editorMaxHeight, max(DS.Size.editorMinHeight, ceil(used) + DS.Space.xxs))
            if height != next { height = next }
        }
    }
}
