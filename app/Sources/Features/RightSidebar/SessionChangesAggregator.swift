import Foundation
import SololabCore

struct SessionEdit: Equatable, Sendable {
    let turn: Int
    let stepID: String
    let diff: FileDiff
}

struct FileLineStats: Equatable, Sendable {
    let added: Int
    let removed: Int
}

// Unchanged files keep their identity across revisions, including their already computed statistics.
final class SessionFileChange: Identifiable, Sendable {
    var id: String { path }
    let path: String
    let edits: [SessionEdit]
    let netDiff: FileDiff?
    let stats: FileLineStats?
    let restored: Bool

    init(path: String, edits: [SessionEdit], netDiff: FileDiff?, stats: FileLineStats?) {
        self.path = path
        self.edits = edits
        self.netDiff = netDiff
        self.stats = stats
        restored = netDiff.map { $0.oldText == $0.newText } ?? false
    }

    func fragment(at section: Int, byEdit: Bool) -> String? {
        guard netDiff == nil || byEdit, edits.indices.contains(section) else { return nil }
        return edits[section].diff.newText
    }
}

/// Build once on the worker that produced a list, never while laying out individual rows.
struct InspectorFileIndex: Sendable {
    let paths: [String]
    private(set) var positions: [String: Int] = [:]
    private(set) var duplicateNames: Set<String> = []

    init(_ paths: [String] = []) {
        self.paths = paths
        var names: Set<String> = []
        for (i, path) in paths.enumerated() {
            positions[path] = i
            let name = (path as NSString).lastPathComponent
            if !names.insert(name).inserted { duplicateNames.insert(name) }
        }
    }
}

enum SessionChangesAggregator {
    // Only normalize the snapshot's spelling. Historical diffs must also work offline, after
    // a deletion or when the project has moved. Disk actions independently use WorkspaceFileLink.
    static func path(_ raw: String, root: String?) -> String {
        var path = raw
        if raw.lowercased().hasPrefix("file://"), let url = URL(string: raw),
           url.isFileURL, ["", "localhost"].contains(url.host ?? "") {
            path = url.path
        }
        let absolute = path.hasPrefix("/")
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == "..", let last = parts.last, last != ".." {
                parts.removeLast()
            } else {
                parts.append(part)
            }
        }
        let normalized = (absolute ? "/" : "") + parts.joined(separator: "/")
        if absolute, var root, !root.isEmpty {
            if !root.hasSuffix("/") { root.append("/") }
            if normalized.hasPrefix(root) { return String(normalized.dropFirst(root.count)) }
        }
        return normalized
    }

    static func aggregate(_ edits: [SessionEdit], previous: [SessionFileChange] = []) -> [SessionFileChange] {
        let byPath = Dictionary(grouping: edits, by: \.diff.path)
        let cached = Dictionary(uniqueKeysWithValues: previous.map { ($0.path, $0) })
        var active: [SessionFileChange] = []
        var restored: [SessionFileChange] = []
        var seen: Set<String> = []
        for edit in edits {
            let path = edit.diff.path
            guard !path.isEmpty, seen.insert(path).inserted, let history = byPath[path] else { continue }
            let item: SessionFileChange
            if let old = cached[path], old.edits == history {
                item = old
            } else {
                let net = netDiff(history)
                let stats = net.map { diff in
                    let counts = UnifiedDiffBuilder.lineStats(oldText: diff.oldText, newText: diff.newText)
                    return FileLineStats(added: counts.added, removed: counts.removed)
                }
                item = SessionFileChange(path: path, edits: history, netDiff: net, stats: stats)
            }
            if item.restored { restored.append(item) } else { active.append(item) }
        }
        return active + restored
    }

    private static func netDiff(_ history: [SessionEdit]) -> FileDiff? {
        guard let first = history.first?.diff, let before = first.oldText else { return nil }
        var after = first.newText
        for edit in history.dropFirst() {
            guard let old = edit.diff.oldText, old == after else { return nil }
            after = edit.diff.newText
        }
        return FileDiff(path: first.path, oldText: before, newText: after)
    }
}
