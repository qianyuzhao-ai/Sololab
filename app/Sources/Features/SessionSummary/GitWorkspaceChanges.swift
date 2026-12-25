import Foundation

struct GitFileChange: Identifiable, Equatable, Sendable {
    enum Status: String, Sendable {
        case modified = "M", added = "A", deleted = "D", renamed = "R", untracked = "?", conflicted = "U"

        var title: String {
            switch self {
            case .modified: "修改"
            case .added: "新建"
            case .deleted: "删除"
            case .renamed: "重命名"
            case .untracked: "未跟踪"
            case .conflicted: "冲突"
            }
        }
    }

    var id: String { path }
    let path: String
    let originalPath: String?
    let status: Status
    var stats: FileLineStats?
    var unborn: Bool
    var binary: Bool
}

enum GitChangesState: Equatable, Sendable {
    case idle
    case notARepository
    case unavailable(String)
    case files([GitFileChange])

    var files: [GitFileChange] {
        if case let .files(items) = self { return items }
        return []
    }
}

extension GitWorkspaceInspector {
    static func changes(in directory: String) async -> GitChangesState {
        guard let root = WorkspaceFileLink.canonicalWorkspaceRoot(directory) else {
            return .unavailable("原项目目录不可访问")
        }
        guard let prefix = repositoryPrefix(root) else { return .notARepository }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        do {
            async let statusRequest = GitReadProcess.run(.status, directory: root.path)
            async let countsRequest = GitReadProcess.run(.numstat(against: .head), directory: root.path)
            let (status, counts) = try await (statusRequest, countsRequest)
            guard status.status == 0 else { throw GitReadProcess.Failure.unavailable }
            var numstat = counts.text
            var working = ""
            if counts.status != 0 {
                guard status.text.hasPrefix("# branch.oid (initial)") else { throw GitReadProcess.Failure.unavailable }
                // An unborn repository has no HEAD. Account for staged additions and subsequent edits separately.
                let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
                async let index = GitReadProcess.run(.numstat(against: .index), directory: root.path, timeout: remaining)
                async let unstaged = GitReadProcess.run(.numstat(against: .working), directory: root.path, timeout: remaining)
                let (staged, delta) = try await (index, unstaged)
                guard staged.status == 0, delta.status == 0 else { throw GitReadProcess.Failure.unavailable }
                numstat = staged.text
                working = delta.text
            }
            try Task.checkCancellation()
            return .files(parseChanges(status.text, numstat: numstat, working: working, prefix: prefix))
        } catch is CancellationError {
            return .idle
        } catch GitReadProcess.Failure.timeout {
            return .unavailable("读取 Git 变更超时，请刷新重试")
        } catch GitReadProcess.Failure.oversized {
            return .unavailable("Git 变更列表过大，请缩小项目目录范围")
        } catch {
            return .unavailable("无法读取 Git 变更，请检查仓库和目录权限")
        }
    }

    // Both porcelain v2 and --no-relative numstat report paths from the repository top level.
    private static func repositoryPrefix(_ root: URL) -> String? {
        var current = root
        while current.path != "/" {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) {
                return current.path == root.path ? "" : String(root.path.dropFirst(current.path.count + 1)) + "/"
            }
            current.deleteLastPathComponent()
        }
        return nil
    }

    static func ignored(_ paths: [String], in root: URL) async throws -> Set<String> {
        guard !paths.isEmpty else { return [] }
        // check-ignore parses a leading colon as pathspec magic even on NUL-delimited
        // stdin. A relative prefix keeps every name literal, including ":!" and ":(glob)".
        let literal = paths.map { $0.hasPrefix(":") ? "./" + $0 : $0 }
        let result = try await GitReadProcess.run(.ignored(literal), directory: root.path)
        guard result.status == 0 || result.status == 1 else { throw GitReadProcess.Failure.unavailable }
        return Set(result.text.split(separator: "\0").map { item in
            var name = item
            if name.hasPrefix("./") { name = name.dropFirst(2) }
            if name.hasSuffix("/") { name = name.dropLast() }
            return String(name)
        })
    }

    private struct Numstat {
        var counts: [String: FileLineStats] = [:]
        var binary: Set<String> = []
    }

    private static func parseNumstat(_ data: String) -> Numstat {
        var stats = Numstat()
        var fields = data.split(separator: "\0").makeIterator()
        while let item = fields.next() {
            let parts = item.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            var path = String(parts[2])
            if path.isEmpty {
                // With -z, a rename has an empty pathname and two additional NUL fields.
                guard fields.next() != nil, let destination = fields.next() else { break }
                path = String(destination)
            }
            if let added = Int(parts[0]), let removed = Int(parts[1]) {
                stats.counts[path] = FileLineStats(added: added, removed: removed)
            } else if parts[0] == "-" {
                stats.binary.insert(path)
            }
        }
        return stats
    }

    static func parseChanges(_ status: String, numstat: String, working: String = "", prefix: String = "") -> [GitFileChange] {
        let stats = parseNumstat(numstat)
        let delta = parseNumstat(working)
        let unborn = status.hasPrefix("# branch.oid (initial)")
        var records = status.split(separator: "\0").makeIterator()
        var files: [GitFileChange] = []
        var seen: Set<String> = []
        while let record = records.next() {
            let count: Int
            switch record.first {
            case "1": count = 8
            case "2": count = 9
            case "u": count = 10
            case "?": count = 1
            default: continue
            }
            let old = record.first == "2" ? records.next().map(String.init) : nil
            let fields = record.split(separator: " ", maxSplits: count, omittingEmptySubsequences: false)
            guard fields.count == count + 1 else { continue }
            let raw = String(fields[count])
            guard raw.hasPrefix(prefix), raw.count > prefix.count else { continue }
            let path = String(raw.dropFirst(prefix.count))
            guard seen.insert(path).inserted else { continue }
            let status: GitFileChange.Status
            let xy = fields[1]
            if record.first == "?" { status = .untracked }
            else if record.first == "u" || xy.contains("U") { status = .conflicted }
            else if xy.contains("D") { status = .deleted }
            else if xy.contains("R") { status = .renamed }
            else if xy.contains("A") || xy.contains("C") { status = .added }
            else { status = .modified }
            let original = old.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
            let binary = stats.binary.contains(raw) || delta.binary.contains(raw)
            var counts = stats.counts[raw]
            if unborn, let change = delta.counts[raw] {
                counts = FileLineStats(added: max(0, (counts?.added ?? 0) + change.added - change.removed), removed: 0)
            }
            files.append(GitFileChange(path: path, originalPath: original, status: status,
                                       stats: binary ? nil : counts, unborn: unborn, binary: binary))
        }
        return files
    }

    static func preview(_ file: GitFileChange, in directory: String) async -> WorkspacePreview {
        guard let root = WorkspaceFileLink.canonicalWorkspaceRoot(directory),
              WorkspaceFileLink.allowsRelativePath(file.path),
              file.originalPath.map(WorkspaceFileLink.allowsRelativePath) != false else {
            return .unavailable("文件不在可访问的工作区内")
        }
        let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent(file.path).path)
        if exists {
            guard let link = WorkspaceFileLink.resolveFile(file.path, root: root.path) else {
                return .unavailable("文件不可访问或不在工作区内")
            }
            if file.status == .untracked || file.unborn {
                return WorkspaceFileLoader.read(path: file.path, root: root.path, asAddition: true)
            }
            let url = URL(fileURLWithPath: link.canonicalPath)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .contentModificationDateKey]),
               let size = values.fileSize, file.binary || size > WorkspaceFileLoader.textLimit {
                return .metadata(WorkspaceFileInfo(type: values.contentType?.localizedDescription ?? "文件",
                                                   size: size, modified: values.contentModificationDate))
            }
        }
        if file.status == .untracked { return .unavailable("文件已移动或删除") }

        do {
            let paths = [file.originalPath, file.path].compactMap { $0 }
            let output = try await GitReadProcess.run(.patch(against: file.unborn ? .index : .head, paths: paths),
                                                      directory: root.path)
            guard output.status == 0 else { throw GitReadProcess.Failure.unavailable }
            if file.binary { return .unavailable("二进制文件，无法预览行级差异") }
            let lines = parsePatch(output.text)
            let badge = file.status == .renamed ? "重命名自 " + (file.originalPath ?? "") : file.status.title
            return .diff([WorkspaceDiffSection(id: 0, badge: badge, lines: lines)])
        } catch GitReadProcess.Failure.timeout {
            return .unavailable("读取 Git 差异超时，请刷新重试")
        } catch {
            return .unavailable("无法读取此文件的 Git 差异")
        }
    }

    static func parsePatch(_ patch: String) -> [UnifiedDiffBuilder.DiffLine] {
        var result: [UnifiedDiffBuilder.DiffLine] = []
        var before = 0, after = 0
        var inHunk = false
        for line in UnifiedDiffBuilder.splitLines(patch) {
            if line.hasPrefix("diff --git ") { inHunk = false }
            if line.hasPrefix("@@ ") {
                let fields = line.split(separator: " ", maxSplits: 3)
                guard fields.count >= 3,
                      let old = Int(fields[1].dropFirst().prefix { $0.isNumber }),
                      let new = Int(fields[2].dropFirst().prefix { $0.isNumber }) else { continue }
                if !result.isEmpty {
                    result.append(.init(id: result.count, kind: .context, oldLineNumber: nil, newLineNumber: nil, text: "⋯"))
                }
                before = old
                after = new
                inHunk = true
                continue
            }
            guard inHunk else { continue }
            let kind: UnifiedDiffBuilder.LineKind
            switch line.first {
            case "+": kind = .added
            case "-": kind = .removed
            case " ": kind = .context
            default: continue
            }
            result.append(.init(id: result.count, kind: kind, oldLineNumber: kind == .added ? nil : before,
                                newLineNumber: kind == .removed ? nil : after, text: String(line.dropFirst())))
            if kind != .added { before += 1 }
            if kind != .removed { after += 1 }
        }
        return result
    }
}
