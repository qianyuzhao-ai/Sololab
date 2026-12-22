import Foundation
import SololabCore
import Testing
@testable import Sololab

struct UsageDatabaseTests {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor @Test func survivesRemovingLogsAndWorkspaceWithoutStoringContent() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = root.appending(path: "test.db")
        let log = root.appending(path: ".pi/agent/sessions/log.jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let time = Int(Date.now.timeIntervalSince1970 - 30)
        let line = """
        {"message":{"role":"assistant","model":"test","timestamp":\(time * 1000),"content":[{"type":"text","text":"secret-code"}],"usage":{"input":2,"cacheRead":1,"cacheWrite":3,"output":4,"cost":{"total":0.5}}}}
        """
        let contents = """
        {"message":{"role":"user","content":"secret-prompt"}}
        {"message":{"role":"toolResult","content":"secret-result"}}
        \(line)
        \(line)
        """
        try contents.write(to: log, atomically: true, encoding: .utf8)
        do {
            let store = WorkbenchStore.openWorkspace(at: workspace, legacy: nil, unreadDefaults: nil)
            store.newChat(.grok)
            let chat = store.current
            chat.draft = "secret-draft"
            chat.blocks = [.prompt("secret-message", ["secret-attachment"]), .prose("secret-reply")]
            chat.usage = [TurnUsage(completedAt: Double(time), model: "grok-4", input: 4, cachedRead: nil,
                                    output: 6, thought: 1, total: 10, cost: nil)]
            store.persist(chat)
            store.archiveChat(chat)
            await store.refreshUsage(home: root, environment: [:])
            await store.refreshUsage(home: root, environment: [:])
            #expect(store.storageError == nil)
            #expect(store.usageSaved)
            #expect(store.usageSamples.count == 3)
        }
        let data = try Data(contentsOf: workspace.appendingPathExtension("usage.sqlite"))
        #expect(data.range(of: Data("secret-".utf8)) == nil)
        try FileManager.default.removeItem(at: log)
        // Replace the chat database with a fresh one. Keep only its usage sidecar.
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(filePath: workspace.path + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        let restored = WorkbenchStore.openWorkspace(at: workspace, legacy: nil, unreadDefaults: nil)
        await restored.refreshUsage(home: root, environment: [:])
        #expect(restored.storageError == nil)
        let report = UsageReport(restored.usageSamples, period: .all, agents: Set(Agent.allCases), now: .now)
        #expect(report.total.calls == 3)
        #expect(report.total[.total] == 30)
        #expect(report.total.billedCalls == 2)
        #expect(report.total.cacheWrites == 6)
        #expect(report.total.activity.results == 1)
    }

    @MainActor @Test func migratesExistingChatsAndAppendsOnlyNewRounds() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "old.db")
        let turn = TurnUsage(completedAt: 1_600_000_000.123, model: "test", input: 4, cachedRead: nil,
                             output: 6, thought: nil, total: 10, cost: nil)
        do {
            let db = try WorkspaceDb(path: url.path, legacyProjects: nil, legacySidebar: nil)
            let store = WorkbenchStore(chats: [], database: db)
            store.newChat(.grok)
            store.current.draft = "active"
            store.current.usage = [turn]
            store.persist(store.current)
            store.newChat(.pi)
            store.current.draft = "archive"
            store.current.usage = [turn]
            store.archiveChat(store.current)
        }
        do {
            let store = WorkbenchStore.openWorkspace(at: url, legacy: nil, unreadDefaults: nil)
            #expect(store.snapshotSamples.count == 2)
            let chat = try #require(store.chats.first { $0.agent == .grok })
            chat.usage.append(turn)
            store.persist(chat)
            store.persist(chat)
            #expect(store.snapshotSamples.count == 3)
        }
        let reopened = WorkbenchStore.openWorkspace(at: url, legacy: nil, unreadDefaults: nil)
        #expect(reopened.snapshotSamples.count == 3)
    }

    @Test func preservesUnknownFieldsAndPreviouslyImportedCallsAfterCutoff() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "usage.sqlite")
        let turn = TurnUsage(completedAt: 1_600_000_000, model: nil, input: nil, cachedRead: 0, output: nil,
                             thought: nil, total: UInt64.max, cost: UsageCost(amount: 0, currency: "USD"))
        var sample = UsageSample(agent: .codex, turn: turn, session: "id", cumulative: 44, activity: UsageActivity())
        try UsageDatabase(url: url).save([sample], source: .log)
        sample.activity = UsageActivity(turns: 1, seconds: 3.5)
        try UsageDatabase(url: url).save([sample], source: .log)
        let saved = try UsageDatabase(url: url).load(.log)
        #expect(saved == [sample])
        #expect(UsageHistory(samples: saved).merging([sample]) == [sample])
    }
}
