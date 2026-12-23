import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct HistoryTests {
    @Test func sentAttachmentPathsSurviveRestartAndReconciliation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("history.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let paths = ["first/photo.png", "second/photo.png"].map { root.appendingPathComponent($0).path }
        let chat = store.current
        chat.native = NativeSession(sessionId: "with-files", cwd: root.path)
        chat.blocks = [.prompt("查看", ["photo.png", "photo.png"], localPaths: paths)]
        store.persist(chat)

        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil).current
        #expect(restored.files.isEmpty)
        #expect(restored.blocks == chat.blocks)
        let merged = try reconcileHistory(local: restored.blocks.compactMap(\.stored), remote: [
            .prompt(text: "查看", files: ["photo.png"]), .text(text: "已完成"),
            .prompt(text: "来自终端", files: [paths[0]])
        ])
        let turns = TurnGrouping.build(blocks: merged.map(Block.init), isSessionRunning: false)
        try #require(turns.count == 2)
        #expect(turns[0].prompt?.localPaths == paths)
        #expect(turns[1].prompt?.localPaths == [])
    }

    @Test func restoreAndArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("history.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let chat = store.current
        chat.title = "记录"
        chat.native = NativeSession(sessionId: "abc", cwd: root.path)
        chat.blocks = [.prompt("test", ["a"]), .prose("reply"), .question("Allow?", ["yes"])]
        chat.draft = "下次继续"
        chat.files = ["a"]
        chat.running = true
        store.togglePin(chat)
        store.newUngroupedChat()
        store.current.draft = "other"
        store.current = chat
        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        #expect(restored.chats.count == 2)
        #expect(restored.current.id == chat.id)
        #expect(restored.current.isPinned && restored.current.origin == .interrupted)
        #expect(restored.current.native == chat.native)
        #expect(restored.current.draft == chat.draft && restored.current.files == chat.files)
        #expect(restored.current.blocks == Array(chat.blocks.dropLast()))
        #expect(!restored.current.running && !restored.current.waiting)
        restored.archiveChat(restored.current)
        let reopened = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        #expect(reopened.chats.count == 1 && reopened.current.draft == "other")
    }

    @Test func sidebarDiscoveryPreservesSelectionGroupingOrderAndArchives() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let draft = store.current
        draft.draft = "keep draft"
        store.addProject(root)
        func entry(_ id: String, _ path: String) -> HistoryEntry {
            HistoryEntry(native: NativeSession(sessionId: id, cwd: path), title: "Same title", updatedAt: "")
        }
        let entries = [entry("one", root.path), entry("two", "/tmp"), entry("two", "/tmp"), entry("three", "/tmp")]
        try store.mergeHistory(entries)
        try store.mergeHistory(entries)
        #expect(store.current === draft && draft.draft == "keep draft")
        #expect(store.chats.count == 4)
        let grouped = try #require(store.folderSessions(in: root.lastPathComponent).first)
        #expect(grouped.native?.sessionId == "one")
        let standalone = try #require(store.chats.first { $0.native?.sessionId == "two" })
        #expect(standalone.project == nil && standalone.blocks.isEmpty)
        store.query = "two"
        #expect(store.sidebarItems.regular.map(\.id) == [.chat(standalone.id)])
        store.query = ""
        store.current = grouped
        store.togglePin(grouped)
        store.moveSidebarItems([.chat(standalone.id)], before: .chat(draft.id))
        let archived = try #require(store.chats.first { $0.native?.sessionId == "three" })
        store.archiveChat(archived)
        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        try restored.mergeHistory(entries)
        #expect(restored.current.id == grouped.id)
        #expect(restored.sidebarItems.pinned.map(\.id) == [.chat(grouped.id)])
        #expect(restored.sidebarItems.regular.map(\.id) == store.sidebarItems.regular.map(\.id))
        #expect(restored.chats.count == 3)
        #expect(!restored.chats.contains { $0.native?.sessionId == "three" })
    }

    @Test func terminalTurnsMergeBeforeSendAndMissingHistoryNeverForks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            echo "$line" >> requests
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
            *session/list*)
                if test -f gone; then echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}'
                else echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"orig","cwd":"'"$PWD"'","title":"example"}]}}'; fi ;;
            *session/load*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"orig","update":{"sessionUpdate":"user_message_chunk","content":{"text":"first"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"orig","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"reply"}}}}'
                if test -f extra; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"orig","update":{"sessionUpdate":"user_message_chunk","content":{"text":"terminal"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"orig"}}' ;;
            *session/prompt*) echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore.openWorkspace(at: root.appendingPathComponent("state.db"), legacy: nil)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        await engine.refreshSidebar()
        try #require(store.historyError == nil)
        let chat = try #require(store.chats.first { $0.native?.sessionId == "orig" })
        let original = chat.native
        #expect(chat.blocks.isEmpty && store.current !== chat)
        let requests = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8)
        #expect(!requests.contains("session/load") && !requests.contains("session/prompt"))
        store.current = chat
        await engine.sync(chat)
        try #require(chat.blocks == [.prompt("first", []), .prose("reply")])
        try Data().write(to: root.appendingPathComponent("extra"))
        chat.draft = "from app"
        engine.send(chat)
        for _ in 0..<300 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("first", []), .prose("reply"), .prompt("terminal", []), .prompt("from app", [])])
        #expect(engine.hasWarmLink(for: chat))
        engine.releaseSession(chat)
        for _ in 0..<100 where engine.hasWarmLink(for: chat) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!engine.hasWarmLink(for: chat))
        try Data().write(to: root.appendingPathComponent("gone"))
        chat.draft = "keep this"
        engine.send(chat)
        for _ in 0..<300 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.draft == "keep this" && chat.native == original)
        let log = try String(contentsOf: root.appendingPathComponent("requests"), encoding: .utf8)
        #expect(!log.contains("session/new") && !log.contains("keep this"))
    }

    // Supply a disposable terminal session whose first answer was SOLOLITE-917.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOLOLAB_TEST_ID"] != nil))
    func liveHistory() async throws {
        let env = ProcessInfo.processInfo.environment
        let id = try #require(env["SOLOLAB_TEST_ID"])
        let cwd = try #require(env["SOLOLAB_TEST_CWD"])
        let db = URL(fileURLWithPath: cwd).appendingPathComponent("test.db")
        let first = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let reader = RustCoreEngineClient(store: first)
        await reader.start(autoSync: false)
        try #require(first.historyError == nil)
        let entries = try await reader.history()
        let entry = try #require(entries.first { $0.native.sessionId == id && $0.native.cwd == cwd })
        try first.mergeHistory([entry])
        first.current = try #require(first.chats.first { $0.native?.sessionId == id })
        await reader.sync(first.current)
        let refreshed = try await reader.history()
        try #require(refreshed.contains { $0.native == entry.native })
        let localID = first.current.id
        reader.shutdown()
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let engine = RustCoreEngineClient(store: store)
        defer { engine.shutdown() }
        let chat = store.current
        try #require(chat.id == localID && chat.native?.sessionId == id)
        try #require(chat.blocks.contains { if case let .prose(s) = $0 { s.contains("SOLOLITE-917") } else { false } })
        if let count = env["SOLOLAB_EXPECT_TURNS"] {
            try #require(chat.blocks.filter { if case .prompt = $0 { true } else { false } }.count == Int(count))
        } else {
            chat.draft = "Do not use tools. Repeat your exact last reply."
            engine.send(chat)
            for _ in 0..<900 where chat.running { try await Task.sleep(for: .milliseconds(100)) }
            try #require(!chat.running && chat.native?.sessionId == id)
            guard case let .prose(text) = chat.blocks.last else {
                Issue.record("Failed to continue: \(String(describing: chat.blocks.last))")
                return
            }
            #expect(text.contains("SOLOLITE-917"))
        }
        let saved = chat.blocks
        try store.mergeHistory([entry])
        await engine.sync(chat)
        #expect(chat.syncError == nil && chat.blocks == saved && store.chats.filter { $0.native?.sessionId == id }.count == 1)
    }
}
