import AppKit
import UniformTypeIdentifiers

enum WorkspaceReference {
    static func isMedia(_ path: String) -> Bool {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return false }
        return [.image, .pdf, .audio, .movie, .video].contains { type.conforms(to: $0) }
    }

    @MainActor @discardableResult
    static func insert(_ path: String, root: String?, into chat: Conversation,
                       lines: ClosedRange<Int>? = nil, attach: Bool = false) -> Bool {
        guard let link = WorkspaceFileLink.resolveFile(path, root: root, lines: lines), link.isStillInWorkspace else {
            return false
        }
        if attach || (lines == nil && isMedia(link.canonicalPath)) {
            guard chat.canAttachFiles else { return false }
            let skipped = chat.attachFiles([URL(fileURLWithPath: link.canonicalPath)])
            guard skipped.isEmpty else { return false }
            ComposerInsertionCenter.shared.focus(chat)
            return true
        }
        return ComposerInsertionCenter.shared.insertReference(link.copyableReference, into: chat)
    }

    @MainActor static func copy(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}
