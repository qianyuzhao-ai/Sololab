import Darwin
import Foundation
import Testing
@testable import Sololab

extension InspectorFixture {
    /// Static miniature repository. HEAD contains "initial", the index contains "staged".
    /// Materialize only the fixture bytes, so all subprocesses in these tests are read-only.
    func repository(unborn: Bool = false) throws {
        try file(".git/HEAD", "ref: refs/heads/main\n")
        for name in [".git/refs/heads", ".git/objects"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let encoded = [
            ".git/objects/e7/9c5e8f964493290a409888d5413a737e8e5dd5": "eJxLyslPUrBgyMzLLMlMzOECACgtBOw=",
            ".git/objects/19/d9cc8584ac2c7dcf57d2680375e80f099dc481": "eJxLyslPUjBnKC5JTE9N4QIAIt4EeQ==",
            ".git/objects/d6/368bd68f5e60d5085ec6123fbf1d487180fc6e": "eJwrKUpNVTA2YzA0MDAzMVFIzk9J1SupKGF4Pieuf5rLZE0uhxkdVx2tiuv6Yq8CADzXECM=",
            ".git/objects/c9/c5141ff90360cfd0bd866539de4105faf35566": "eJyNjUEKwjAQAD3nFXsXJNsm6x5EfIQfSJMNLiSt1LX4fIsvcA5zGpi89K4GGMLBVhEoNBJPhbhGIV+i5yiZcBjrVLEEPiP7mklcettjWeEuL4OL7b7JJ/Vnk5POW2paroBw9Dsu/x4m/9VOZzVNzX0Buk4xBg==",
            ".git/index": "RElSQwAAAAIAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACBpAAAAAAAAAAAAAAABxnZzIWErCx9z1fSaAN16A8JncSBAAhjb2RlLnR4dAAAi+CzH81srPm5Brh0uaEXvueqQiM="
        ]
        for (path, string) in encoded {
            let url = try file(path, "")
            try #require(Data(base64Encoded: string)).write(to: url)
        }
        if !unborn { try file(".git/refs/heads/main", "c9c5141ff90360cfd0bd866539de4105faf35566\n") }
        try file("code.txt", "working\nnext\n")
    }
}

struct GitWorkspaceChangesTests {
    @Test func nulRecordsPreserveRenameSourcesAndOddFilenames() throws {
        let status = [
            "# branch.oid abc", "# branch.head main",
            "1 .M N... 100644 100644 100644 aaa bbb src/file with space.swift",
            "1 A. N... 000000 100644 100644 000 bbb src/ Added\tfile",
            "1 .D N... 100644 100644 000000 aaa bbb src/deleted",
            "2 R. N... 100644 100644 100644 aaa bbb R091 src/new name", "src/old name",
            "u UU N... 100644 100644 100644 100644 aaa bbb ccc src/conflict",
            "? src/a\n?.swift", "? other/file"
        ].joined(separator: "\0") + "\0"
        let stats = ["8\t2\tsrc/file with space.swift", "-\t-\tsrc/ Added\tfile",
                     "0\t6\tsrc/deleted", "2\t1\t", "src/old name", "src/new name"].joined(separator: "\0")
        let result = GitWorkspaceInspector.parseChanges(status, numstat: stats, prefix: "src/")
        #expect(result.map(\.status) == [.modified, .added, .deleted, .renamed, .conflicted, .untracked])
        #expect(result.map(\.path) == ["file with space.swift", " Added\tfile", "deleted", "new name", "conflict", "a\n?.swift"])
        #expect(result[0].stats == FileLineStats(added: 8, removed: 2))
        #expect(result[1].binary)
        #expect(result[3].originalPath == "old name")
        #expect(result[3].stats == FileLineStats(added: 2, removed: 1))
        #expect(GitWorkspaceInspector.parsePorcelainV2(status)?.dirtyFileCount == 7)
    }

    @Test func gitHunksRetainRealLineNumbersAndIgnoreHeaders() {
        let lines = GitWorkspaceInspector.parsePatch("""
        diff --git a/a b/a
        --- a/a
        +++ b/a
        @@ -18,2 +18,3 @@ something
         unchanged
        -old
        +new
        +extra
        @@ -47 +48 @@
        --- literal
        +++ literal
        \\ No newline at end of file
        """)
        #expect(lines.map(\.newLineNumber) == [18, nil, 19, 20, nil, nil, 48])
        #expect(lines.map(\.oldLineNumber) == [18, 19, nil, nil, nil, 47, nil])
        #expect(lines.last?.text == "++ literal")
    }

    @Test(arguments: [true, false]) func liveStatusAndOnDemandPatchKeepIndexIntact(unborn: Bool) async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository(unborn: unborn)
        try fixture.file("dir/首个\n文件.txt", "new\n")
        try fixture.file(".gitignore", "ignored/\n")
        try fixture.file("ignored/cache")
        let root = fixture.root
        let index = root.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let date = try index.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let state = await GitWorkspaceInspector.changes(in: root.path)
        let changes = state.files
        #expect(changes.count == 3, "\(state)")
        let code = try #require(changes.first(where: { $0.path == "code.txt" }))
        #expect(code.unborn == unborn)
        #expect(code.stats == FileLineStats(added: 2, removed: unborn ? 0 : 1))
        let preview = await GitWorkspaceInspector.preview(code, in: root.path)
        guard case let .diff(sections) = preview else { Issue.record("未取得 Git 差异"); return }
        let lines = try #require(sections.first?.lines)
        #expect(lines.map(\.text) == (unborn ? ["working", "next"] : ["initial", "working", "next"]))
        let subfolder = await GitWorkspaceInspector.changes(in: root.appendingPathComponent("dir").path)
        #expect(subfolder.files.map(\.path) == ["首个\n文件.txt"])
        let ignored = try await GitWorkspaceInspector.ignored(["ignored/", "dir/"], in: root)
        #expect(ignored == ["ignored"])
        let summary = await GitWorkspaceInspector.inspect(directory: root.path)
        guard case let .repository(status) = summary else { Issue.record("摘要未识别仓库"); return }
        #expect(status.dirtyFileCount == changes.count)
        #expect(try Data(contentsOf: index) == before)
        #expect(try index.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        #expect(!FileManager.default.fileExists(atPath: index.path + ".lock"))
    }

    @Test func largeIgnoreBatchDrainsBothPipesAndRespondsToCancellation() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file(".gitignore", "build/\n")
        let names = (0..<9000).map { "build/ignored-\($0)" }
        let ignored = try await GitWorkspaceInspector.ignored(names, in: fixture.root)
        #expect(ignored.count == names.count)
        let task = Task { try await GitWorkspaceInspector.ignored(names, in: fixture.root) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}

extension GitWorkspaceChangesTests {
    @Test func unrelatedProcessesCannotInheritGitPipes() throws {
        let pipe = try GitReadProcess.isolatedPipe()
        for handle in [pipe.fileHandleForReading, pipe.fileHandleForWriting] {
            let flags = fcntl(handle.fileDescriptor, F_GETFD)
            #expect(flags >= 0 && flags & FD_CLOEXEC != 0)
        }
    }

    @Test func timedOutIgnorePipeDoesNotPreventTheNextRead() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file(".gitignore", "generated/\n")
        let requests = (0..<12_000).map { "generated/\($0)" }
        do {
            _ = try await GitReadProcess.run(.ignored(requests), directory: fixture.root.path, timeout: 0)
            Issue.record("超时读取应及时终止")
        } catch GitReadProcess.Failure.timeout {}
        let next = try await GitWorkspaceInspector.ignored(["generated/", "code.txt"], in: fixture.root)
        #expect(next == ["generated"])
    }

    @Test func gitIgnoreAcceptsLiteralPunctuationAndLineBreaks() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file(".gitignore", "*.tmp\n")
        for name in [":(glob)literal.txt", ":!example.tmp", "two\nlines.tmp", "name?[1].txt"] {
            try fixture.file(name)
        }
        let reader = try #require(WorkspaceDirectoryReader(path: fixture.root.path))
        let files = try await reader.children(of: [""])[""] ?? []
        #expect(Set(files.filter(\.ignored).map(\.name)) == [":!example.tmp", "two\nlines.tmp"])
        #expect(files.contains { $0.name == ":(glob)literal.txt" })
    }
}
