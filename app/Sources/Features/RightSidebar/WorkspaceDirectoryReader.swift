import Foundation

struct WorkspaceNode: Identifiable, Equatable, Sendable {
    var id: String { path }
    let path: String
    let isDirectory: Bool
    let symbolic: Bool
    let hidden: Bool
    var ignored: Bool
    let name: String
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

    private struct Entry {
        let folder: String
        let gitPath: String
        var node: WorkspaceNode
    }

    /// A single huge directory must not defeat cancellation or the search budget. Reuse each
    /// check-ignore invocation across folders, but release the URLs as soon as the batch is full.
    private func visit(_ folders: [String], receive: ([Entry]) async throws -> Bool) async throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .isRegularFileKey]
        var entries: [Entry] = []
        func flush() async throws -> Bool {
            guard !entries.isEmpty else { return true }
            try Task.checkCancellation()
            if git {
                let paths = entries.map { entry in
                    entry.gitPath + (entry.node.isDirectory && !entry.node.symbolic ? "/" : "")
                }
                let ignored = try await GitWorkspaceInspector.ignored(paths, in: root)
                for i in entries.indices where ignored.contains(entries[i].gitPath) {
                    entries[i].node.ignored = true
                }
            }
            let more = try await receive(entries)
            entries.removeAll(keepingCapacity: true)
            return more
        }
        for folder in folders {
            try Task.checkCancellation()
            guard let directory = WorkspaceFileLink.resolveDirectory(folder, root: root) else {
                if folder.isEmpty { throw CocoaError(.fileReadNoSuchFile) }
                continue
            }
            var failure: Error?
            let urls = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                       options: .skipsSubdirectoryDescendants) { _, error in
                failure = error
                return false
            }
            guard let urls else {
                if folders.count == 1 || folder.isEmpty { throw CocoaError(.fileReadNoPermission) }
                continue
            }
            // Git refuses paths beyond a symlink. Check the validated in-workspace target,
            // while keeping the spelling of the alias for the tree and expansion state.
            let gitPrefix = directory.path == root.path ? "" : String(directory.path.dropFirst(root.path.count + 1)) + "/"
            func readBatch() throws {
                while entries.count < 2048, let url = urls.nextObject() as? URL {
                    try Task.checkCancellation()
                    let name = url.lastPathComponent
                    guard WorkspaceFileLink.allowsRelativePath(name),
                          let values = try? url.resourceValues(forKeys: keys) else { continue }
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
                    let node = WorkspaceNode(path: path, isDirectory: isDirectory, symbolic: symbolic,
                                             hidden: hidden, ignored: ignored, name: name)
                    entries.append(Entry(folder: folder, gitPath: gitPrefix + name, node: node))
                }
            }
            repeat {
                try autoreleasepool { try readBatch() }
                guard entries.count == 2048 else { break }
                if try await !flush() { return }
            } while true
            if let failure, folders.count == 1 || folder.isEmpty { throw failure }
        }
        _ = try await flush()
    }

    func children(of folders: [String]) async throws -> [String: [WorkspaceNode]] {
        var result: [String: [WorkspaceNode]] = [:]
        for folder in folders { result[folder] = [] }
        try await visit(folders) { entries in
            for entry in entries { result[entry.folder, default: []].append(entry.node) }
            return true
        }
        for folder in folders {
            try Task.checkCancellation()
            result[folder]?.sort {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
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
                else {
                    let path = entry.path.lowercased()
                    if path.contains(needle) { score = 3 }
                    else if Self.subsequence(needle, in: path) { score = 4 }
                    else { continue }
                }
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
        var lastEmission: ContinuousClock.Instant?
        while cursor < pending.count {
            try Task.checkCancellation()
            let batch = Array(pending[cursor..<min(cursor + 64, pending.count)])
            cursor += batch.count
            try await visit(batch) { entries in
                for entry in entries {
                    let node = entry.node
                    guard node.visible(showHidden: showHidden) else { continue }
                    if node.isDirectory {
                        // Never recursively index directory aliases. They can lead back into other aliases.
                        if !node.symbolic { pending.append(node.path) }
                    } else {
                        if result.files.count >= limit {
                            result.truncated = true
                            return false
                        }
                        result.files.append(node)
                    }
                }
                if !result.files.isEmpty,
                   lastEmission.map({ ContinuousClock.now - $0 > .milliseconds(200) }) ?? true {
                    try await partial(result)
                    lastEmission = .now
                }
                return true
            }
            if result.truncated { break }
        }
        try Task.checkCancellation()
        return result
    }
}
