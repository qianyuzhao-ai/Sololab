import SwiftUI

struct Editor: NSViewRepresentable {
    var chatID: UUID? = nil
    @Binding var text: String
    @Binding var height: CGFloat
    var sendShortcut: SendShortcut = .returnKey
    var onFileDrop: (([URL]) -> Void)?
    var onFileTargetChange: ((Bool) -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onSlashKeyCommand: ((SlashKeyAction) -> Bool)?
    var onInterject: (() -> Void)?
    let submit: () -> Void

    final class Delegate: NSObject, NSTextViewDelegate {
        var owner: Editor
        init(_ owner: Editor) { self.owner = owner }

        func textDidBeginEditing(_ notification: Notification) {
            owner.onFocusChange?(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            owner.onFocusChange?(false)
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner.text = view.string
            ComposerInsertionCenter.shared.notifyUserTyped()
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard view.isEditable, !view.hasMarkedText() else { return false }

            if let slashHandler = owner.onSlashKeyCommand {
                switch selector {
                case #selector(NSResponder.moveUp(_:)):
                    if slashHandler(.moveUp) { return true }
                case #selector(NSResponder.moveDown(_:)):
                    if slashHandler(.moveDown) { return true }
                case #selector(NSResponder.insertTab(_:)):
                    if slashHandler(.confirm) { return true }
                case #selector(NSResponder.cancelOperation(_:)):
                    if slashHandler(.dismiss) { return true }
                case #selector(NSResponder.insertNewline(_:)):
                    let modifiers = NSApp.currentEvent?.modifierFlags ?? []
                    if !modifiers.contains(.shift), slashHandler(.confirm) {
                        return true
                    }
                default:
                    break
                }
            }

            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            switch owner.sendShortcut {
            case .returnKey:
                if modifiers.contains(.shift) {
                    view.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    owner.submit()
                }
            case .commandReturn:
                if modifiers.contains(.command) {
                    owner.submit()
                } else {
                    view.insertNewlineIgnoringFieldEditor(nil)
                }
            }
            return true
        }
    }

    final class ComposerTextView: NSTextView {
        var onFileDrop: (([URL]) -> Void)?
        var onFileTargetChange: ((Bool) -> Void)?

        private func canPasteAttachments(_ action: Selector?) -> Bool {
            action == #selector(paste(_:)) && isEditable && onFileDrop != nil
                && ComposerPaste.supportsAttachments(.general)
        }

        override func validateMenuItem(_ item: NSMenuItem) -> Bool {
            canPasteAttachments(item.action) || super.validateMenuItem(item)
        }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            canPasteAttachments(item.action) || super.validateUserInterfaceItem(item)
        }

        override func paste(_ sender: Any?) {
            if isEditable, let onFileDrop {
                do {
                    let urls = try ComposerPaste.urls(from: .general)
                    if !urls.isEmpty {
                        onFileDrop(urls)
                        return
                    }
                } catch {
                    presentError(error)
                    return
                }
            }
            super.paste(sender)
        }

        override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
            [.fileURL] + super.acceptableDragTypes
        }

        override func dragOperation(for dragInfo: any NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
            guard dragInfo.draggingPasteboard.types?.contains(.fileURL) == true else {
                return super.dragOperation(for: dragInfo, type: type)
            }
            guard isEditable, onFileDrop != nil else { return [] }
            onFileTargetChange?(true)
            return .copy
        }

        override func cleanUpAfterDragOperation() {
            onFileTargetChange?(false)
            super.cleanUpAfterDragOperation()
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let board = sender.draggingPasteboard
            guard board.types?.contains(.fileURL) == true else {
                return super.performDragOperation(sender)
            }
            defer { cleanUpAfterDragOperation() }
            let urls = DroppedFile.urls(from: board)
            guard isEditable, let onFileDrop, !urls.isEmpty else { return false }
            onFileDrop(urls)
            window?.makeFirstResponder(self)
            return true
        }

        var onCommandReturn: (() -> Void)?
        var onOptionCommandReturn: (() -> Void)?
        var onFocusStateChanged: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
            let result = super.becomeFirstResponder()
            if result { onFocusStateChanged?(true) }
            return result
        }

        override func resignFirstResponder() -> Bool {
            let result = super.resignFirstResponder()
            if result { onFocusStateChanged?(false) }
            return result
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if isEditable, isReturn, !hasMarkedText(), window?.firstResponder === self {
                if flags == .command, let onCommandReturn {
                    onCommandReturn()
                    return true
                }
                if flags == [.command, .option], let onOptionCommandReturn {
                    onOptionCommandReturn()
                    return true
                }
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = DS.Typography.bodyReadingLineSpacing

        let view = ComposerTextView()
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.font = DS.Typography.editorNSFont
        view.textColor = DS.Color.editorNSTextColor
        view.insertionPointColor = DS.Color.editorNSTextColor
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [
            .font: DS.Typography.editorNSFont,
            .foregroundColor: DS.Color.editorNSTextColor,
            .paragraphStyle: paragraph
        ]
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        view.onCommandReturn = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return }
            if coordinator.owner.onSlashKeyCommand?(.confirm) == true { return }
            switch coordinator.owner.sendShortcut {
            case .commandReturn:
                coordinator.owner.submit()
            case .returnKey:
                if let onInterject = coordinator.owner.onInterject {
                    onInterject()
                } else {
                    coordinator.owner.submit()
                }
            }
        }
        view.onOptionCommandReturn = { [weak coordinator = context.coordinator] in
            guard let coordinator, coordinator.owner.sendShortcut == .commandReturn else { return }
            if coordinator.owner.onSlashKeyCommand?(.confirm) == true { return }
            if let onInterject = coordinator.owner.onInterject {
                onInterject()
            } else {
                coordinator.owner.submit()
            }
        }
        view.onFocusStateChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.owner.onFocusChange?(focused)
        }
        scroll.documentView = view
        if let chatID {
            ComposerInsertionCenter.shared.register(textView: view, for: chatID)
        }
        DispatchQueue.main.async { if view.isEditable { view.window?.makeFirstResponder(view) } }
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Delegate) {
        if let view = scroll.documentView as? ComposerTextView {
            ComposerInsertionCenter.shared.unregister(textView: view)
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let view = scroll.documentView as? ComposerTextView else { return }
        if let chatID {
            ComposerInsertionCenter.shared.register(textView: view, for: chatID)
        }
        view.isEditable = context.environment.isEnabled
        view.onFileDrop = onFileDrop
        view.onFileTargetChange = onFileTargetChange
        view.onCommandReturn = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return }
            if coordinator.owner.onSlashKeyCommand?(.confirm) == true { return }
            switch coordinator.owner.sendShortcut {
            case .commandReturn:
                coordinator.owner.submit()
            case .returnKey:
                if let onInterject = coordinator.owner.onInterject {
                    onInterject()
                } else {
                    coordinator.owner.submit()
                }
            }
        }
        view.onOptionCommandReturn = { [weak coordinator = context.coordinator] in
            guard let coordinator, coordinator.owner.sendShortcut == .commandReturn else { return }
            if coordinator.owner.onSlashKeyCommand?(.confirm) == true { return }
            if let onInterject = coordinator.owner.onInterject {
                onInterject()
            } else {
                coordinator.owner.submit()
            }
        }
        view.onFocusStateChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.owner.onFocusChange?(focused)
        }
        if view.string != text && !view.hasMarkedText() {
            view.string = text
            let endPos = (text as NSString).length
            view.setSelectedRange(NSRange(location: endPos, length: 0))
        }
        DispatchQueue.main.async {
            guard let container = view.textContainer, let layout = view.layoutManager else { return }
            layout.ensureLayout(for: container)
            let used = max(layout.usedRect(for: container).height, layout.extraLineFragmentRect.maxY)
            let next = min(DS.Size.editorMaxHeight, max(DS.Size.editorMinHeight, ceil(used) + DS.Space.xxs))
            if height != next { height = next }
        }
    }
}
