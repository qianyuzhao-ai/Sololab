import AppKit
import Foundation
import SwiftUI

private struct MarkdownWorkspaceRootKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct OpenWorkspaceFileKey: EnvironmentKey {
    static let defaultValue: (@MainActor (WorkspaceFileLink) -> Void)? = nil
}

extension EnvironmentValues {
    var markdownWorkspaceRoot: String? {
        get { self[MarkdownWorkspaceRootKey.self] }
        set { self[MarkdownWorkspaceRootKey.self] = newValue }
    }

    var openWorkspaceFile: (@MainActor (WorkspaceFileLink) -> Void)? {
        get { self[OpenWorkspaceFileKey.self] }
        set { self[OpenWorkspaceFileKey.self] = newValue }
    }
}

struct WorkspaceFileLink: Equatable, Sendable, Identifiable {
    let canonicalPath: String
    let relativePath: String
    let fileName: String
    let startLine: Int?
    let endLine: Int?
    let sourceURL: URL
    private let canonicalRoot: String

    var id: String {
        "\(canonicalPath)#\(startLine ?? 0)-\(endLine ?? 0)"
    }

    var lineRangeDisplay: String? {
        guard let start = startLine, start > 0 else { return nil }
        if let end = endLine, end > start {
            return "\(start)–\(end)"
        }
        return "\(start)"
    }

    var pillLabel: String {
        if let range = lineRangeDisplay {
            return "\(fileName):\(range)"
        }
        return fileName
    }

    var copyableReference: String {
        guard let start = startLine, start > 0 else { return relativePath }
        if let end = endLine, end > start {
            return "\(relativePath):\(start)-\(end)"
        }
        return "\(relativePath):\(start)"
    }

    private static let blockedBundleExtensions: Set<String> = [
        "app", "framework", "bundle", "kext", "plugin", "pkg", "dmg",
        "command", "action", "workflow", "xpc", "appex", "scpt", "applescript"
    ]

    private static let blockedLauncherBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.apple.scripteditor2",
        "com.apple.automator",
        "com.apple.jarlauncher",
        "dev.warp.warp-stable",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty"
    ]

    static func parseLineFragment(_ fragment: String?) -> (start: Int?, end: Int?) {
        guard let raw = fragment?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return (nil, nil)
        }
        // Supports `L10`, `L10-L20`, `L10-20`, `L10C2-L20C8`, `10-20`
        let parts = raw.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let token = parts.first, let first = parseSingleLineToken(token) else {
            return (nil, nil)
        }
        if parts.count == 1 { return (first, nil) }
        guard let second = parseSingleLineToken(parts[1]), second >= first else { return (nil, nil) }
        return (first, second)
    }

    private static func parseSingleLineToken(_ token: Substring) -> Int? {
        var slice = token[...]
        if slice.first == "L" || slice.first == "l" {
            slice = slice.dropFirst()
        }
        let position = slice.split(omittingEmptySubsequences: false) { $0 == "C" || $0 == "c" }
        guard (1...2).contains(position.count),
              position.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) && (Int32($0) ?? 0) > 0 })
        else { return nil }
        return Int(position[0])
    }

    static func canonicalWorkspaceRoot(_ path: String?) -> URL? {
        guard let path, !path.isEmpty, !path.utf8.contains(0) else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: expanded, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        var directory: ObjCBool = false
        guard url.path != "/", FileManager.default.fileExists(atPath: url.path, isDirectory: &directory),
              directory.boolValue, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    static func allowsRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.utf8.contains(0) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            let name = String(part)
            return !name.isEmpty && name != "." && name != ".." && name.lowercased() != ".git"
                && name != ".DS_Store" && !blockedBundleExtensions.contains((name as NSString).pathExtension.lowercased())
        }
    }

    /// File-tree and Git paths are literal. A filename ending in :12 or #L3 is not a link fragment.
    static func resolveFile(_ path: String, root: String?, lines: ClosedRange<Int>? = nil) -> WorkspaceFileLink? {
        guard allowsRelativePath(path), let directory = canonicalWorkspaceRoot(root) else { return nil }
        let file = directory.appendingPathComponent(path, isDirectory: false)
        guard var parts = URLComponents(url: file, resolvingAgainstBaseURL: false) else { return nil }
        if let lines {
            parts.fragment = "L\(lines.lowerBound)-L\(lines.upperBound)"
        }
        guard let url = parts.url else { return nil }
        return resolve(url: url, workspaceRoot: directory.path)
    }

    static func resolveDirectory(_ path: String, root: URL) -> URL? {
        guard let canonical = canonicalWorkspaceRoot(root.path), canonical.path == root.path else { return nil }
        if path.isEmpty { return canonical }
        guard allowsRelativePath(path) else { return nil }
        let target = canonical.appendingPathComponent(path, isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        let prefix = canonical.path + "/"
        guard target.path.hasPrefix(prefix),
              allowsRelativePath(String(target.path.dropFirst(prefix.count))),
              (try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
        return target
    }

    /// Validates that `url` is a `file://` URL strictly inside `workspaceRoot` pointing to an existing regular source/document file.
    static func resolve(url: URL, workspaceRoot: String?) -> WorkspaceFileLink? {
        guard url.scheme?.lowercased() == "file",
              ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil,
              let workspaceRoot,
              !workspaceRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let fm = FileManager.default
        guard let canonicalRoot = canonicalWorkspaceRoot(workspaceRoot)?.path else { return nil }

        let rawPath = url.path
        guard !rawPath.isEmpty, rawPath.hasPrefix("/") else { return nil }
        let targetURL = URL(fileURLWithPath: rawPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonicalTarget = targetURL.path

        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard canonicalTarget.hasPrefix(rootPrefix) else {
            return nil
        }

        // Reject bundle/package/executable-archive path components anywhere under the target path.
        let relative = String(canonicalTarget.dropFirst(rootPrefix.count))
        guard allowsRelativePath(relative) else { return nil }
        for component in targetURL.pathComponents {
            let ext = (component as NSString).pathExtension.lowercased()
            if !ext.isEmpty && blockedBundleExtensions.contains(ext) {
                return nil
            }
        }

        var targetIsDir: ObjCBool = false
        guard fm.fileExists(atPath: canonicalTarget, isDirectory: &targetIsDir),
              !targetIsDir.boolValue else {
            return nil
        }

        guard let values = try? targetURL.resourceValues(forKeys: [.isRegularFileKey, .isApplicationKey, .isPackageKey]),
              values.isRegularFile == true, values.isApplication != true, values.isPackage != true else { return nil }

        let fileName = targetURL.lastPathComponent
        guard !fileName.isEmpty else { return nil }
        let lines = parseLineFragment(url.fragment)
        if url.fragment != nil && lines.start == nil { return nil }

        return WorkspaceFileLink(
            canonicalPath: canonicalTarget,
            relativePath: relative,
            fileName: fileName,
            startLine: lines.start,
            endLine: lines.end,
            sourceURL: url,
            canonicalRoot: canonicalRoot
        )
    }

    /// Resolves a raw ACP tool location or resource path (`path`, `path:line`, `path:start-end`, or `file://` URI)
    /// strictly inside `workspaceRoot`, returning `nil` for outside-workspace, missing, or bundle/executable paths.
    static func resolveLocation(_ rawLocation: String, workspaceRoot: String?) -> WorkspaceFileLink? {
        let trimmed = rawLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let workspaceRoot,
              !workspaceRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        if trimmed.lowercased().hasPrefix("file://"), let fileURL = URL(string: trimmed) {
            return resolve(url: fileURL, workspaceRoot: workspaceRoot)
        }

        var rawPathPart = trimmed
        var fragment: String? = nil

        if let hashIdx = rawPathPart.lastIndex(of: "#") {
            let afterHash = String(rawPathPart[rawPathPart.index(after: hashIdx)...])
            let parsed = parseLineFragment(afterHash)
            if parsed.start != nil {
                fragment = afterHash
                rawPathPart = String(rawPathPart[..<hashIdx])
            }
        }

        if fragment == nil, let colonIdx = rawPathPart.lastIndex(of: ":") {
            let suffix = String(rawPathPart[rawPathPart.index(after: colonIdx)...])
            // Handle optional `:line:col` or `:line-endLine`
            var candidateLine = suffix
            let beforeColon = String(rawPathPart[..<colonIdx])
            if let prevColon = beforeColon.lastIndex(of: ":") {
                let mid = String(beforeColon[beforeColon.index(after: prevColon)...])
                if parseSingleLineToken(mid[...]) != nil && (Int32(suffix) ?? 0) > 0 {
                    candidateLine = mid
                    rawPathPart = String(beforeColon[..<prevColon])
                } else if parseLineFragment(candidateLine).start != nil {
                    rawPathPart = beforeColon
                }
            } else if parseLineFragment(candidateLine).start != nil {
                rawPathPart = beforeColon
            }
            if rawPathPart != trimmed {
                fragment = candidateLine
            }
        }

        let expandedRoot = (workspaceRoot as NSString).expandingTildeInPath
        let fullPath: String
        if rawPathPart.hasPrefix("/") {
            fullPath = rawPathPart
        } else if rawPathPart.hasPrefix("~/") {
            fullPath = (rawPathPart as NSString).expandingTildeInPath
        } else {
            fullPath = (expandedRoot as NSString).appendingPathComponent(rawPathPart)
        }

        var components = URLComponents()
        components.scheme = "file"
        components.path = fullPath
        components.fragment = fragment
        guard let builtURL = components.url else { return nil }
        return resolve(url: builtURL, workspaceRoot: workspaceRoot)
    }

    var isStillInWorkspace: Bool {
        Self.resolve(url: sourceURL, workspaceRoot: canonicalRoot) == self
    }

    /// The requesting agent supplies only the path and a 1-based line. Choose
    /// a known GUI editor scheme ourselves and target the application explicitly.
    enum LineEditor: String, CaseIterable {
        case code = "com.microsoft.VSCode"
        case insiders = "com.microsoft.VSCodeInsiders"
        case cursor = "com.todesktop.230313mzl4w4u92"
        case zed = "dev.zed.Zed"
        case xcode = "com.apple.dt.Xcode"

        var scheme: String {
            switch self {
            case .code: "vscode"
            case .insiders: "vscode-insiders"
            case .cursor: "cursor"
            case .zed: "zed"
            case .xcode: "xcode"
            }
        }
    }

    func lineURL(for editor: LineEditor) -> URL? {
        guard let startLine, startLine > 0, isStillInWorkspace else { return nil }
        var components = URLComponents()
        components.scheme = editor.scheme
        if editor == .xcode {
            components.host = "open"
            components.queryItems = [
                URLQueryItem(name: "url", value: URL(fileURLWithPath: canonicalPath).absoluteString),
                URLQueryItem(name: "line", value: String(startLine))
            ]
            return components.url
        }
        components.host = "file"
        components.path = canonicalPath + ":\(startLine):1"
        return components.url
    }

    @MainActor func openAtLine(in editor: LineEditor, application: URL) {
        guard Bundle(url: application)?.bundleIdentifier == editor.rawValue,
              let url = lineURL(for: editor) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in
                guard isStillInWorkspace else { return }
                NSWorkspace.shared.open([URL(fileURLWithPath: canonicalPath)], withApplicationAt: application,
                                        configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    @MainActor func revealInFinder() {
        guard isStillInWorkspace else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: canonicalPath)])
    }

    @MainActor func copyRelativeReference() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyableReference, forType: .string)
    }

    @MainActor func openInDefaultEditor() {
        guard isStillInWorkspace else { return }
        let fileURL = URL(fileURLWithPath: canonicalPath)
        let isOptionPressed = NSApp.currentEvent?.modifierFlags.contains(.option) == true
        if isOptionPressed {
            revealInFinder()
            return
        }

        let isSafeEditorApp: (URL) -> Bool = { appURL in
            guard let bundleID = Bundle(url: appURL)?.bundleIdentifier?.lowercased() else {
                return false
            }
            return !Self.blockedLauncherBundleIDs.contains(bundleID)
        }

        let isExecutableOnDisk = FileManager.default.isExecutableFile(atPath: canonicalPath)
        if !isExecutableOnDisk,
           let directApp = NSWorkspace.shared.urlForApplication(toOpen: fileURL),
           isSafeEditorApp(directApp) {
            if startLine != nil, let bundleID = Bundle(url: directApp)?.bundleIdentifier,
               let editor = LineEditor(rawValue: bundleID) {
                openAtLine(in: editor, application: directApp)
                return
            }
            NSWorkspace.shared.open([fileURL], withApplicationAt: directApp, configuration: NSWorkspace.OpenConfiguration())
            return
        }

        let probeTextURL = FileManager.default.temporaryDirectory.appendingPathComponent("sololab-editor-probe.txt")
        if let textEditorApp = NSWorkspace.shared.urlForApplication(toOpen: probeTextURL),
           isSafeEditorApp(textEditorApp) {
            NSWorkspace.shared.open([fileURL], withApplicationAt: textEditorApp, configuration: NSWorkspace.OpenConfiguration())
            return
        }

        revealInFinder()
    }
}
