import Foundation
import ImageIO
import SololabCore
import UniformTypeIdentifiers

struct WorkspaceDiffSection: Identifiable, Equatable, Sendable {
    typealias Line = UnifiedDiffBuilder.DiffLine
    let id: Int
    var title: String?
    var badge: String?
    var stepID: String?
    let lines: [Line]

    var firstChangedLine: Int? {
        guard let index = lines.firstIndex(where: { $0.kind != .context }) else { return nil }
        return lines[index...].first(where: { $0.newLineNumber != nil })?.newLineNumber
            ?? lines[..<index].last?.newLineNumber ?? lines[index].oldLineNumber
    }

    static func session(_ change: SessionFileChange, byEdit: Bool) -> [Self] {
        func section(_ diff: FileDiff, index: Int, title: String? = nil, step: String? = nil) -> Self {
            let badge: String?
            if diff.oldText == nil { badge = "无前序快照" }
            else if diff.oldText == diff.newText { badge = "已还原" }
            else if diff.oldText == "" { badge = "新建" }
            else if diff.newText.isEmpty { badge = "清空" }
            else { badge = nil }
            return Self(id: index, title: title, badge: badge, stepID: step,
                        lines: UnifiedDiffBuilder.buildLines(oldText: diff.oldText, newText: diff.newText))
        }
        if let net = change.netDiff, !byEdit { return [section(net, index: 0)] }
        return change.edits.enumerated().map { index, edit in
            section(edit.diff, index: index, title: edit.turn < 0 ? "会话记录" : "第 \(edit.turn + 1) 轮编辑",
                    step: edit.stepID)
        }
    }
}

struct WorkspaceFileInfo: Equatable, Sendable {
    let type: String
    let size: Int
    let modified: Date?
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

enum WorkspacePreview: Sendable {
    case diff([WorkspaceDiffSection])
    case source([String])
    case image(CGImage, width: Int, height: Int, info: WorkspaceFileInfo)
    case metadata(WorkspaceFileInfo)
    case unavailable(String)

    // Folder-level events often concern a different file. Compare the bounded result away
    // from the main actor before deciding whether to reset a reader's scroll and selection.
    func matches(_ other: WorkspacePreview) async -> Bool {
        switch (self, other) {
        case let (.source(a), .source(b)): a == b
        case let (.diff(a), .diff(b)): a == b
        case let (.metadata(a), .metadata(b)): a == b
        case let (.unavailable(a), .unavailable(b)): a == b
        case let (.image(_, w, h, a), .image(_, otherWidth, otherHeight, b)):
            w == otherWidth && h == otherHeight && a == b
        default: false
        }
    }

    var startLine: Int? {
        guard case let .diff(sections) = self else { return nil }
        return sections.first?.firstChangedLine
    }
}

enum WorkspaceFileLoader {
    static let textLimit = 1_048_576

    static func read(path: String, root: String?, asAddition: Bool = false) -> WorkspacePreview {
        guard let link = WorkspaceFileLink.resolveFile(path, root: root) else {
            return .unavailable("文件不可访问或不在工作区内")
        }
        let url = URL(fileURLWithPath: link.canonicalPath)
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .contentModificationDateKey])
            let info = WorkspaceFileInfo(type: values.contentType?.localizedDescription ?? "文件",
                                         size: values.fileSize ?? 0, modified: values.contentModificationDate)
            guard !Task.isCancelled, link.isStillInWorkspace else { throw CancellationError() }
            if values.contentType?.conforms(to: .image) == true, !asAddition {
                // Ask ImageIO for a bounded, orientation-correct thumbnail. Avoid decoding the full raster.
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1720,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let size = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                      let width = size[kCGImagePropertyPixelWidth] as? Int,
                      let height = size[kCGImagePropertyPixelHeight] as? Int,
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary) else {
                    return .metadata(info)
                }
                return .image(thumbnail, width: width, height: height, info: info)
            }
            guard info.size <= textLimit else { return .metadata(info) }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard link.isStillInWorkspace else { throw CancellationError() }
            let data = try handle.read(upToCount: textLimit + 1) ?? Data()
            guard data.count <= textLimit, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                return .metadata(info)
            }
            if asAddition {
                return .diff([WorkspaceDiffSection(id: 0, badge: "新建",
                    lines: UnifiedDiffBuilder.buildLines(oldText: "", newText: text))])
            }
            return .source(UnifiedDiffBuilder.splitLines(text))
        } catch {
            return .unavailable("无法读取文件，请检查路径与访问权限")
        }
    }
}
