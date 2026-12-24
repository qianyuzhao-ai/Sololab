import AppKit
import Foundation
import SwiftUI

private struct MarkdownWorkspaceRootKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var markdownWorkspaceRoot: String? {
        get { self[MarkdownWorkspaceRootKey.self] }
        set { self[MarkdownWorkspaceRootKey.self] = newValue }
    }
}

struct WorkspaceFileLink: Equatable, Sendable, Identifiable {
    let canonicalPath: String
    let relativePath: String
    let fileName: String
    let startLine: Int?
    let endLine: Int?
    let sourceURL: URL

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
        let parts = raw.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parseSingleLineToken(parts[0]) else {
            return (nil, nil)
        }
        if parts.count == 2, let second = parseSingleLineToken(parts[1]), second >= first {
            return (first, second)
        }
        return (first, nil)
    }

    private static func parseSingleLineToken(_ token: Substring) -> Int? {
        var slice = token[...]
        if slice.first == "L" || slice.first == "l" {
            slice = slice.dropFirst()
        }
        let digits = slice.prefix { $0.isNumber }
        guard !digits.isEmpty, let value = Int(digits), value > 0 else {
            return nil
        }
        return value
    }

    /// Validates that `url` is a `file://` URL strictly inside `workspaceRoot` pointing to an existing regular source/document file.
    static func resolve(url: URL, workspaceRoot: String?) -> WorkspaceFileLink? {
        guard url.scheme?.lowercased() == "file",
              let workspaceRoot,
              !workspaceRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let fm = FileManager.default
        let expandedRoot = (workspaceRoot as NSString).expandingTildeInPath
        guard expandedRoot.hasPrefix("/") else { return nil }
        let canonicalRoot = URL(fileURLWithPath: expandedRoot)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        var rootIsDir: ObjCBool = false
        guard canonicalRoot != "/",
              fm.fileExists(atPath: canonicalRoot, isDirectory: &rootIsDir),
              rootIsDir.boolValue else {
            return nil
        }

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
        guard !relative.isEmpty else { return nil }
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

        if let values = try? targetURL.resourceValues(forKeys: [.isRegularFileKey, .isApplicationKey, .isPackageKey]) {
            if values.isRegularFile != true || values.isApplication == true || values.isPackage == true {
                return nil
            }
        }

        let fileName = targetURL.lastPathComponent
        guard !fileName.isEmpty else { return nil }
        let lines = parseLineFragment(url.fragment)

        return WorkspaceFileLink(
            canonicalPath: canonicalTarget,
            relativePath: relative,
            fileName: fileName,
            startLine: lines.start,
            endLine: lines.end,
            sourceURL: url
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
                if Int(mid) != nil && Int(suffix) != nil {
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

    @MainActor func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: canonicalPath)])
    }

    @MainActor func copyRelativeReference() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyableReference, forType: .string)
    }

    @MainActor func openInDefaultEditor() {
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
