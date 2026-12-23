import Foundation

enum GitWorkspaceInspector {
    private static let gitTimeoutSeconds: TimeInterval = 1.5

    static func inspect(directory: String?) async -> GitWorkspaceState {
        guard let raw = directory?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .noWorkspace
        }
        let expanded = (raw as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
            return .directoryMissing
        }

        let directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
        guard let gitDirURL = locateGitDirectory(startingAt: directoryURL) else {
            return .notARepository
        }

        if let output = await runGitStatusPorcelainV2(in: expanded),
           let parsed = parsePorcelainV2(output) {
            return .repository(parsed)
        }

        if let headStatus = readHeadFallback(gitDirectory: gitDirURL) {
            return .repository(headStatus)
        }

        return .unavailable("无法读取 Git 分支信息")
    }

    /// Walks up parent directories to locate `.git` (supports standard repositories and `git worktree` pointer files).
    static func locateGitDirectory(startingAt directoryURL: URL) -> URL? {
        let fm = FileManager.default
        var current = directoryURL.standardizedFileURL

        while true {
            let dotGit = current.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    return dotGit
                }
                if let pointer = try? String(contentsOf: dotGit, encoding: .utf8),
                   let resolved = parseGitDirPointer(pointer, relativeTo: current) {
                    return resolved
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return nil
            }
            current = parent
        }
    }

    static func parseGitDirPointer(_ content: String, relativeTo repoRoot: URL) -> URL? {
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("gitdir:") {
                let rawPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                guard !rawPath.isEmpty else { return nil }
                if rawPath.hasPrefix("/") {
                    return URL(fileURLWithPath: rawPath, isDirectory: true)
                }
                return repoRoot.appendingPathComponent(rawPath, isDirectory: true).standardizedFileURL
            }
        }
        return nil
    }

    static func parsePorcelainV2(_ output: String) -> GitRepositoryStatus? {
        var branchHead: String?
        var branchOID: String?
        var ahead = 0
        var behind = 0
        var dirtyCount = 0

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .newlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("# branch.head ") {
                branchHead = String(line.dropFirst("# branch.head ".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("# branch.oid ") {
                branchOID = String(line.dropFirst("# branch.oid ".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("# branch.ab ") {
                let tokens = line.dropFirst("# branch.ab ".count).split(separator: " ")
                for token in tokens {
                    if token.hasPrefix("+"), let val = Int(token.dropFirst()) {
                        ahead = max(0, val)
                    } else if token.hasPrefix("-"), let val = Int(token.dropFirst()) {
                        behind = max(0, val)
                    }
                }
            } else if line.hasPrefix("1 ") || line.hasPrefix("2 ") || line.hasPrefix("u ") || line.hasPrefix("? ") {
                dirtyCount += 1
            }
        }

        guard let head = branchHead, !head.isEmpty else {
            return nil
        }

        if head == "(detached)" {
            let shortHash: String = {
                guard let oid = branchOID, !oid.isEmpty, oid != "(initial)" else { return "detached" }
                return String(oid.prefix(7))
            }()
            return GitRepositoryStatus(
                branchName: shortHash,
                isDetachedHead: true,
                dirtyFileCount: dirtyCount,
                aheadCount: ahead,
                behindCount: behind
            )
        }

        return GitRepositoryStatus(
            branchName: head,
            isDetachedHead: false,
            dirtyFileCount: dirtyCount,
            aheadCount: ahead,
            behindCount: behind
        )
    }

    static func parseHeadFileContent(_ content: String) -> GitRepositoryStatus? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("ref:") {
            let ref = trimmed.dropFirst("ref:".count).trimmingCharacters(in: .whitespaces)
            let branch: String
            if ref.hasPrefix("refs/heads/") {
                branch = String(ref.dropFirst("refs/heads/".count))
            } else {
                branch = ref
            }
            guard !branch.isEmpty else { return nil }
            return GitRepositoryStatus(
                branchName: branch,
                isDetachedHead: false,
                dirtyFileCount: 0,
                aheadCount: 0,
                behindCount: 0
            )
        }
        return GitRepositoryStatus(
            branchName: String(trimmed.prefix(7)),
            isDetachedHead: true,
            dirtyFileCount: 0,
            aheadCount: 0,
            behindCount: 0
        )
    }

    private static func readHeadFallback(gitDirectory: URL) -> GitRepositoryStatus? {
        let headURL = gitDirectory.appendingPathComponent("HEAD")
        guard let content = try? String(contentsOf: headURL, encoding: .utf8) else {
            return nil
        }
        return parseHeadFileContent(content)
    }

    private static func runGitStatusPorcelainV2(in directory: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runGitStatusSync(in: directory))
            }
        }
    }

    private static func runGitStatusSync(in directory: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory, "status", "--porcelain=v2", "--branch"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            semaphore.signal()
        }

        do {
            try process.run()
        } catch {
            return nil
        }

        let waitResult = semaphore.wait(timeout: .now() + gitTimeoutSeconds)
        if waitResult == .timedOut {
            process.terminate()
            return nil
        }

        guard process.terminationStatus == 0 else {
            return nil
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
