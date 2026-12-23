import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct CodexTests {
    @Test func sameNativeIDDoesNotMixProviders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        let entry = HistoryEntry(native: NativeSession(sessionId: "same", cwd: root.path), title: "shared", updatedAt: "1")
        for agent in [Agent.agy, .codex] {
            try store.mergeHistory([entry], for: agent)
        }
        let codex = try #require(store.chats.first { $0.agent == .codex })
        let agy = try #require(store.chats.first { $0.agent == .agy && $0.native != nil })
        #expect(codex.id != agy.id)
        store.current = codex
        codex.draft = "pending"
        codex.syncedAt = "v-codex"
        store.persist(codex)
        store.archiveChat(agy)
        let restored = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        try restored.mergeHistory([entry], for: .agy)
        try restored.mergeHistory([entry], for: .codex)
        #expect(restored.chats.count == 1 && restored.current.agent == .codex)
        #expect(restored.current.draft == "pending" && restored.current.syncedAt == "v-codex")
        #expect(restored.current.native?.sessionId == "same")
        #expect(restored.storageError == nil)
    }

    @Test func codexStartsAndSendsWhenAntigravityIsMissing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 0 ] || exit 64
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
            *session/list*) echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}' ;;
            *session/new*) echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx","models":{"currentModelId":"codex-test"}}}' ;;
            *session/prompt*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable, .agy: root.appendingPathComponent("missing")])
        defer { engine.shutdown() }
        await engine.start(autoSync: true)
        #expect(store.launchStatus == nil && store.historyErrors[.agy] != nil && store.historyErrors[.codex] == nil)
        store.selectAgent(.codex)
        let chat = store.current
        chat.draft = "test"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.native?.sessionId == "cx" && chat.model == "codex-test")
        #expect(chat.blocks == [.prompt("test", []), .prose("ok")])
        #expect(chat.usage.count == 1 && chat.usage.first?.total == nil)
        store.selectAgent(.agy)
        #expect(store.current !== chat && store.current.native == nil && chat.agent == .codex)
    }

    @Test func activeWriterLocksOnlyThatChatUntilReplaySucceeds() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*) result='{"sessions":[{"sessionId":"cx","cwd":"'"$PWD"'","updatedAt":"1"}]}' ;;
            *session/load*)
                if test -f locked; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32600,"message":"Invalid request","data":{"reason":"thread_active_writer"}}}'
                    continue
                fi
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"user_message_chunk","content":{"text":"saved"}}}}'
                result='{"sessionId":"cx"}' ;;
            *) touch unexpected; exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let chat = Conversation("添加用量统计面板", .codex, project: nil)
        chat.native = NativeSession(sessionId: "cx", cwd: root.path)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }
        await engine.refreshSidebar(for: .codex)
        await engine.sync(chat)
        let saved = [Block.prompt("saved", [])]
        #expect(chat.blocks == saved && chat.syncedAt == "1")

        let locked = root.appendingPathComponent("locked")
        try Data().write(to: locked)
        chat.draft = " draft "
        chat.files = [locked.path]
        await engine.sync(chat, checkAccess: true)
        #expect(chat.isExternallyLocked && !chat.syncing && chat.syncError == nil)
        engine.send(chat)
        #expect(!chat.running && chat.draft == " draft " && chat.files == [locked.path])
        #expect(chat.blocks == saved)

        try FileManager.default.removeItem(at: locked)
        await engine.sync(chat)
        #expect(!chat.isExternallyLocked && chat.blocks == saved)

        // Another client acquired the writer after we opened the conversation.
        try Data().write(to: locked)
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running && chat.isExternallyLocked && chat.pendingInput == nil)
        #expect(chat.draft == " draft " && chat.files == [locked.path])
        #expect(chat.blocks == saved)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
    }

    @Test func ephemeralStatusCommandStaysOutOfTranscriptAndDoesNotBreakSubsequentTurns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
            *session/list*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx","cwd":"'"$PWD"'","updatedAt":"1"}]}}' ;;
            *session/new*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx","models":{"currentModelId":"gpt-test"}}}' ;;
            *session/load*)
                if test -f turn1; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"hello"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hi"}}}}'
                fi
                if test -f turn2; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"next question"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"next reply"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx"}}' ;;
            *session/prompt*'"/status'* )
                printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"**Model:** gpt-test\n**Context window:** 10% used"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *session/prompt*'"hello"'*)
                touch turn1
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hi"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *session/prompt*'"next question"'*)
                touch turn2
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"next reply"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let db = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current
        chat.draft = "hello"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("hello", []), .prose("hi")])
        #expect(chat.usage.count == 1)

        // Running /status must display in ephemeral commandOutput, never in chat.blocks or SQLite.
        chat.draft = "/status 他是可以查询的啊"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("hello", []), .prose("hi")])
        #expect(chat.usage.count == 1)
        let output = try #require(chat.commandOutput)
        #expect(output.command == "/status 他是可以查询的啊")
        #expect(!output.isRunning && !output.isError)
        #expect(output.text.contains("gpt-test"))

        // Reopening SQLite must not contain /status in blocks or mark chat as interrupted.
        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let restoredChat = try #require(restored.chats.first { $0.id == chat.id })
        #expect(restoredChat.blocks == [.prompt("hello", []), .prose("hi")])
        #expect(restoredChat.origin == .active)

        // Next normal message succeeds without replay mismatch and clears commandOutput.
        chat.draft = "next question"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.commandOutput == nil)
        #expect(chat.blocks == [
            .prompt("hello", []), .prose("hi"),
            .prompt("next question", []), .prose("next reply")
        ])
        await engine.sync(chat, checkAccess: true)
        #expect(chat.syncError == nil)

        // Legacy cached session already polluted with /status recovers cleanly on sync.
        let legacy = Conversation("旧会话", .codex, [
            .prompt("hello", []), .prose("hi"),
            .prompt("/status 他是可以查询的啊", []),
            .prose("Model: gpt-test"),
            .note("CLI 回放与本地记录不一致，已保留本地记录。")
        ], project: root.lastPathComponent)
        legacy.native = NativeSession(sessionId: "cx", cwd: root.path)
        legacy.syncError = "CLI 回放与本地记录不一致，已保留本地记录。"
        legacy.draft = "保留草稿"
        legacy.files = ["draft.txt"]
        #expect(legacy.isComposerLocked && !legacy.canAttachFiles)
        engine.send(legacy)
        #expect(!legacy.running)
        await engine.sync(legacy, checkAccess: true)
        #expect(legacy.syncError == nil)
        #expect(!legacy.isComposerLocked && legacy.canAttachFiles)
        #expect(legacy.draft == "保留草稿" && legacy.files == ["draft.txt"])
        #expect(legacy.blocks == [
            .prompt("hello", []), .prose("hi"),
            .prompt("next question", []), .prose("next reply")
        ])
    }

    @Test func compactCommandStaysEphemeralAndRecoversLegacyTranscript() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
            *session/list*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx","cwd":"'"$PWD"'","updatedAt":"1"}]}}' ;;
            *session/new*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx","models":{"currentModelId":"gpt-test"}}}' ;;
            *session/load*)
                if test -f turn1; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"hello"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hi"}}}}'
                fi
                if test -f compacted; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"tool_call","toolCallId":"cmp-1","kind":"think","title":"Compact conversation","status":"completed"}}}'
                fi
                if test -f turn2; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"after compact"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"continued"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx"}}' ;;
            *session/prompt*'"/compact'* )
                touch compacted
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"tool_call","toolCallId":"cmp-1","kind":"think","title":"Compact conversation","status":"in_progress"}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"tool_call_update","toolCallId":"cmp-1","status":"completed"}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *session/prompt*'"hello"'*)
                touch turn1
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hi"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *session/prompt*'"after compact"'*)
                touch turn2
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"continued"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let db = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current
        chat.draft = "hello"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("hello", []), .prose("hi")])

        // Running /compact emits a passive think/Compact conversation tool_call.
        // It must remain in commandOutput and never pollute chat.blocks or SQLite.
        chat.draft = "/compact"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("hello", []), .prose("hi")])
        let output = try #require(chat.commandOutput)
        #expect(output.command == "/compact")
        #expect(!output.isRunning && !output.isError)
        #expect(output.text == "命令已执行。")

        // Subsequent message reloads the session (whose replay appends Compact conversation
        // to turn 1 without a /compact user_message_chunk) and continues without mismatch.
        chat.draft = "after compact"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.commandOutput == nil)
        #expect(chat.blocks == [
            .prompt("hello", []), .prose("hi"),
            .prompt("after compact", []), .prose("continued")
        ])
        await engine.sync(chat, checkAccess: true)
        #expect(chat.syncError == nil)

        // Legacy cached session already polluted with /compact + Compact conversation tool_call
        // + duplicate mismatch notes recovers cleanly on sync while preserving draft.
        let legacy = Conversation("旧压缩会话", .codex, [
            .prompt("hello", []), .prose("hi"),
            .prompt("/compact", []),
            .tool(ToolItem(id: "cmp-1", kind: .other, title: "Compact conversation", status: .completed)),
            .note("CLI 回放与本地记录不一致，已保留本地记录。"),
            .note("CLI 回放与本地记录不一致，已保留本地记录。")
        ], project: root.lastPathComponent)
        legacy.native = NativeSession(sessionId: "cx", cwd: root.path)
        legacy.syncError = "CLI 回放与本地记录不一致，已保留本地记录。"
        legacy.draft = "继续开发"
        await engine.sync(legacy, checkAccess: true)
        #expect(legacy.syncError == nil)
        #expect(!legacy.isComposerLocked)
        #expect(legacy.draft == "继续开发")
        #expect(legacy.blocks == [
            .prompt("hello", []), .prose("hi"),
            .prompt("after compact", []), .prose("continued")
        ])
    }

    // Use a disposable external ACP session. Only load the supplied ID.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOLOLAB_CODEX_TEST_ID"] != nil))
    func liveCodexHistory() async throws {
        let env = ProcessInfo.processInfo.environment
        let id = try #require(env["SOLOLAB_CODEX_TEST_ID"])
        let root = URL(fileURLWithPath: try #require(env["SOLOLAB_CODEX_TEST_CWD"])).resolvingSymlinksInPath()
        let path = root.appendingPathComponent("sololab-test.db")
        let first = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        let reader = RustCoreEngineClient(store: first, endpoints: [.codex: nil])
        await reader.start(autoSync: false)
        try #require(first.historyError == nil)
        let entries = try await reader.history(for: .codex)
        let entry = try #require(entries.first { $0.native.sessionId == id })
        try #require(URL(fileURLWithPath: entry.native.cwd).resolvingSymlinksInPath().path == root.path)
        try first.mergeHistory([entry], for: .codex)
        first.current = try #require(first.chats.first { $0.native?.sessionId == id })
        await reader.sync(first.current)
        try #require(first.current.syncError == nil)
        reader.shutdown()
        let restored = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        let app = RustCoreEngineClient(store: restored, endpoints: [.codex: nil])
        defer { app.shutdown() }
        let chat = restored.current
        try #require(chat.agent == .codex && chat.native?.sessionId == id)
        try #require(chat.blocks.contains { if case let .prose(s) = $0 { s.contains("SOLO-CODEX-274") } else { false } })
        if let expected = env["SOLOLAB_CODEX_EXPECT_TURNS"] {
            #expect(chat.blocks.filter { if case .prompt = $0 { true } else { false } }.count == Int(expected))
        } else {
            chat.draft = "Do not use tools. Repeat your exact previous reply."
            app.send(chat)
            for _ in 0..<900 where chat.running { try await Task.sleep(for: .milliseconds(100)) }
            try #require(!chat.running && chat.native?.sessionId == id)
            guard case let .prose(text) = chat.blocks.last else {
                Issue.record("Codex did not reply: \(String(describing: chat.blocks.last))")
                return
            }
            #expect(text.contains("SOLO-CODEX-274"))
        }
        let snapshot = chat.blocks
        await app.sync(chat)
        #expect(chat.blocks == snapshot && chat.syncError == nil)
    }
}
