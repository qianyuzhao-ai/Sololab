import Foundation

struct WorkspaceNode: Identifiable, Equatable, Sendable {
    var id: String { path }
    let path: String
    let isDirectory: Bool
    let symbolic: Bool
    let hidden: Bool
    var ignored: Bool
    var name: String { (path as NSString).lastPathComponent }
    var depth: Int { path.utf8.filter { $0 == 47 }.count }
    func visible(showHidden: Bool) -> Bool { showHidden || (!hidden && !ignored) }
}

struct WorkspaceDirectoryReader: Sendable {
    static let indexLimit = 20_000
    private static let visibleDotfiles: Set<String> = [
        ".gitignore", ".gitattributes", ".gitmodules", ".env.example", ".editorconfig",
        ".swiftlint.yml", ".swiftformat", ".prettierrc", ".npmignore", ".dockerignore"
    ]
    private static let artifacts: Set<String> = [
        "node_modules", ".build", "target", "DerivedData", "__pycache__", ".venv", "dist", ".next"
    ]

    let root: URL
    let git: Bool

    init?(path: String) {
        guard let root = WorkspaceFileLink.canonicalWorkspaceRoot(path) else { return nil }
        self.root = root
        git = GitWorkspaceInspector.locateGitDirectory(startingAt: root) != nil
    }

    /// Load a single level for each requested folder. Reuse one check-ignore process for
    /// the entire batch, including during breadth-first search of large repositories.
    func children(of folders: [String]) async throws -> [String: [WorkspaceNode]] {
        var result: [String: [WorkspaceNode]] = [:]
        var paths: [String] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .isRegularFileKey]
        for folder in folders {
            try Task.checkCancellation()
            guard let directory = WorkspaceFileLink.resolveDirectory(folder, root: root) else {
                if folder.isEmpty { throw CocoaError(.fileReadNoSuchFile) }
                continue
            }
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
            } catch {
                if folders.count == 1 || folder.isEmpty { throw error }
                continue
            }
            var nodes: [WorkspaceNode] = []
            for url in urls {
                try Task.checkCancellation()
                let name = url.lastPathComponent
                guard WorkspaceFileLink.allowsRelativePath(name),
                      let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                let path = folder.isEmpty ? name : folder + "/" + name
                let symbolic = values.isSymbolicLink == true
                var isDirectory = values.isDirectory == true
                if symbolic {
                    if let target = WorkspaceFileLink.resolveDirectory(path, root: root) {
                        guard directory.path != target.path, !directory.path.hasPrefix(target.path + "/") else { continue }
                        isDirectory = true
                    } else {
                        guard WorkspaceFileLink.resolveFile(path, root: root.path) != nil else { continue }
                    }
                } else if !isDirectory && values.isRegularFile != true { continue }
                let hidden = (name.hasPrefix(".") || values.isHidden == true) && !Self.visibleDotfiles.contains(name)
                let ignored = !git && isDirectory && Self.artifacts.contains(name)
                nodes.append(WorkspaceNode(path: path, isDirectory: isDirectory, symbolic: symbolic,
                                           hidden: hidden, ignored: ignored))
                if git { paths.append(path + (isDirectory && !symbolic ? "/" : "")) }
            }
            result[folder] = nodes.sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        if git, !paths.isEmpty {
            var ignored: Set<String> = []
            for offset in stride(from: 0, to: paths.count, by: 4096) {
                try Task.checkCancellation()
                let batch = Array(paths[offset..<min(offset + 4096, paths.count)])
                ignored.formUnion(try await GitWorkspaceInspector.ignored(batch, in: root))
            }
            for (directory, entries) in result {
                result[directory] = entries.map { entry in
                    var node = entry
                    node.ignored = ignored.contains(node.path)
                    return node
                }
            }
        }
        return result
    }

    struct Index: Sendable {
        var files: [WorkspaceNode] = []
        var truncated = false

        func matches(_ term: String) async throws -> [WorkspaceNode] {
            let needle = term.lowercased()
            var buckets = Array(repeating: [WorkspaceNode](), count: 5)
            for entry in files {
                try Task.checkCancellation()
                let name = entry.name.lowercased()
                let score: Int
                if name == needle { score = 0 }
                else if name.contains(needle) { score = 1 }
                else if Self.subsequence(needle, in: name) { score = 2 }
                else if entry.path.lowercased().contains(needle) { score = 3 }
                else if Self.subsequence(needle, in: entry.path.lowercased()) { score = 4 }
                else { continue }
                buckets[score].append(entry)
            }
            return buckets.flatMap { $0 }
        }

        private static func subsequence(_ needle: String, in text: String) -> Bool {
            var remaining = text[...]
            for character in needle {
                guard let i = remaining.firstIndex(of: character) else { return false }
                remaining = remaining[remaining.index(after: i)...]
            }
            return true
        }
    }

    func index(showHidden: Bool, limit: Int = indexLimit,
               partial: @Sendable (Index) async throws -> Void = { _ in }) async throws -> Index {
        var result = Index()
        var pending = [""]
        var cursor = 0
        var lastEmission = ContinuousClock.now
        while cursor < pending.count {
            try Task.checkCancellation()
            let batch = Array(pending[cursor..<min(cursor + 64, pending.count)])
            cursor += batch.count
            let children = try await children(of: batch)
            for directory in batch {
                for node in children[directory] ?? [] where node.visible(showHidden: showHidden) {
                    if node.isDirectory {
                        // Never recursively index directory aliases. They can lead back into other aliases.
                        if !node.symbolic { pending.append(node.path) }
                    } else {
                        if result.files.count >= limit {
                            result.truncated = true
                            return result
                        }
                        result.files.append(node)
                    }
                }
            }
            if cursor == 1 || ContinuousClock.now - lastEmission > .milliseconds(200) {
                try await partial(result)
                lastEmission = .now
            }
        }
        return result
    }
}
