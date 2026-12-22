import AppKit
import CoreTransferable
import UniformTypeIdentifiers

// Only accept local file URLs. Plain text and web links remain native text drags.
struct DroppedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .fileURL) { data in
            guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            return DroppedFile(url: url)
        }
    }

    @MainActor static func urls(from pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }
}

struct ComposerAttachment {
    let name: String
    private let type: UTType?

    init(_ path: String) {
        name = (path as NSString).lastPathComponent
        type = UTType(filenameExtension: (name as NSString).pathExtension)
    }

    var isImage: Bool { type?.conforms(to: .image) == true }
    var isVideo: Bool { type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true }

    var label: String {
        name.count <= 32 ? name : String(name.prefix(19)) + "…" + name.suffix(12)
    }

    var symbol: String {
        guard let type else { return "doc" }
        if isImage { return "photo" }
        if isVideo { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        return type.conforms(to: .text) ? "doc.text" : "doc"
    }
}

extension Conversation {
    var canAttachFiles: Bool { !running && !waiting && !syncing && !isExternallyLocked }

    // Keep the order of a mixed drop and report skipped entries without discarding valid ones.
    func attachFiles(_ urls: [URL]) -> [String] {
        guard canAttachFiles else { return [] }
        var skipped: [String] = []
        var known = Set(files)
        for url in urls {
            guard url.isFileURL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  FileManager.default.isReadableFile(atPath: url.path) else {
                skipped.append(url.lastPathComponent)
                continue
            }
            let path = url.standardizedFileURL.path
            if known.insert(path).inserted { files.append(path) }
        }
        return skipped
    }
}
