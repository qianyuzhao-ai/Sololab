import AppKit
import UniformTypeIdentifiers

enum WorkspaceReference {
    static func isMedia(_ path: String) -> Bool {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return false }
        return [.image, .pdf, .audio, .movie, .video].contains { type.conforms(to: $0) }
    }

    @MainActor static func dragProvider(_ path: String, root: String?, chat: Conversation) -> NSItemProvider {
        guard chat.canAttachFiles, let link = WorkspaceFileLink.resolveFile(path, root: root),
              link.isStillInWorkspace else { return NSItemProvider() }
        return NSItemProvider(object: URL(fileURLWithPath: link.canonicalPath) as NSURL)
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

/// A disconnected edit is numbered within its own ACP fragment. Look up a file position
/// only when the user requests a citation or editor jump, never during session aggregation.
struct WorkspaceLineOrigin: Sendable, Equatable {
    let first: Int?
    static let absolute = Self(first: 1)
    static let unknown = Self(first: nil)

    func resolve(_ lines: ClosedRange<Int>) -> ClosedRange<Int>? {
        guard let first else { return nil }
        let offset = first - 1
        return (lines.lowerBound + offset)...(lines.upperBound + offset)
    }

    static func locate(_ fragment: String, path: String, root: String?) async -> Self {
        guard !Task.isCancelled, !fragment.isEmpty, fragment.utf8.count <= WorkspaceFileLoader.textLimit,
              case let .source(lines) = WorkspaceFileLoader.read(path: path, root: root) else { return .unknown }
        let needle = UnifiedDiffBuilder.splitLines(fragment).joined(separator: "\n")
        let file = lines.joined(separator: "\n")
        guard !Task.isCancelled, !needle.isEmpty,
              let match = file.range(of: needle, options: .literal) else { return .unknown }
        let next = file.index(after: match.lowerBound)
        guard file.range(of: needle, options: .literal, range: next..<file.endIndex) == nil else { return .unknown }
        let start = file[..<match.lowerBound].utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) }
        return Self(first: start)
    }
}
