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

    @Test func lockFreeSessionReadPreviewsActiveTerminalSessionAndOnlyLocksOnWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            echo "$line" >> requests.log
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}},"_meta":{"sessionRead":{"supported":true}}}}' ;;
            *"session/list"*)
                ts="1"
                if test -f terminal_extra; then ts="2"; fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-read","cwd":"'"$PWD"'","updatedAt":"'"$ts"'"}]}}' ;;
            *"_session/read"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"initial"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"reply-1"}}}}'
                if test -f terminal_extra; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"from-terminal"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"reply-2"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"session/load"*)
                if test -f locked; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32600,"message":"Invalid request","data":{"reason":"thread_active_writer"}}}'
                    continue
                fi
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"initial"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"reply-1"}}}}'
                if test -f terminal_extra; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"from-terminal"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"reply-2"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-read"}}' ;;
            *"session/prompt"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-read","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"from-sololab"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        // External terminal holds active writer lock from the start.
        let locked = root.appendingPathComponent("locked")
        try Data().write(to: locked)
        let attachment = root.appendingPathComponent("note.md")
        try "# Note".write(to: attachment, atomically: true, encoding: .utf8)

        let chat = Conversation("无锁预览测试", .codex, project: nil)
        chat.native = NativeSession(sessionId: "cx-read", cwd: root.path)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        // 1. Sidebar preview & background synchronizeRecent must use _session/read without thread_active_writer lock!
        await engine.refreshSidebar(for: .codex)
        await engine.sync(chat, checkAccess: true)
        #expect(!chat.isExternallyLocked && chat.syncError == nil)
        #expect(chat.blocks == [.prompt("initial", []), .prose("reply-1")])

        try Data().write(to: root.appendingPathComponent("terminal_extra"))
        await engine.synchronizeRecent()
        #expect(!chat.isExternallyLocked && chat.syncError == nil)
        #expect(chat.blocks == [
            .prompt("initial", []), .prose("reply-1"),
            .prompt("from-terminal", []), .prose("reply-2")
        ])
        let previewLog = try String(contentsOf: root.appendingPathComponent("requests.log"), encoding: .utf8)
        #expect(previewLog.contains("\"_session/read\"") && !previewLog.contains("\"session/load\""))

        // 2. Sending while external writer still holds lock captures InUse and preserves draft + attachment.
        chat.draft = "继续追问"
        chat.files = [attachment.path]
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running && chat.isExternallyLocked)
        #expect(chat.draft == "继续追问" && chat.files == [attachment.path])

        // 3. Clicking retry while external terminal is still open keeps the lock state honest.
        await engine.sync(chat, checkAccess: true)
        #expect(chat.isExternallyLocked)
        #expect(chat.draft == "继续追问" && chat.files == [attachment.path])

        // 4. Closing external terminal and clicking retry unlocks and allows resuming.
        try FileManager.default.removeItem(at: locked)
        await engine.sync(chat, checkAccess: true)
        #expect(!chat.isExternallyLocked && chat.syncError == nil)
        #expect(chat.draft == "继续追问" && chat.files == [attachment.path])
    }

    @Test func warmLinkReusesSamePidAcrossConsecutiveTurnsAndReleasesCleanly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            echo "$line" >> requests.log
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{},"close":{}}},"_meta":{"sessionRead":{"supported":true}}}}' ;;
            *"session/new"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-warm","configOptions":[{"id":"model","category":"model","currentValue":"gpt-5","options":[{"value":"gpt-5","name":"GPT-5"},{"value":"gpt-5-mini","name":"GPT-5 Mini"}]}]}}' ;;
            *"session/set_config_option"*)
                echo "$$" >> config_pids.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"configOptions":[{"id":"model","category":"model","currentValue":"gpt-5-mini","options":[{"value":"gpt-5","name":"GPT-5"},{"value":"gpt-5-mini","name":"GPT-5 Mini"}]}]}}' ;;
            *"session/prompt"*)
                echo "$$" >> prompt_pids.log
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-warm","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"pong"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"session/close"*)
                echo "$$" >> closed_pids.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current
        chat.modelId = "gpt-5"
        chat.model = "GPT-5"
        for idx in 1...3 {
            if idx == 3 {
                chat.modelId = "gpt-5-mini"
                chat.model = "GPT-5 Mini"
            }
            chat.draft = "turn-\(idx)"
            engine.send(chat)
            for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!chat.running)
        }

        #expect(engine.hasWarmLink(for: chat))
        let pids = try String(contentsOf: root.appendingPathComponent("prompt_pids.log"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        #expect(pids.count == 3 && Set(pids).count == 1)

        // Differential config update sent only on turn 3 when model changed from gpt-5 to gpt-5-mini.
        let configCalls = (try? String(contentsOf: root.appendingPathComponent("config_pids.log"), encoding: .utf8))?
            .split(whereSeparator: \.isNewline) ?? []
        #expect(configCalls.count == 1)

        let requests = try String(contentsOf: root.appendingPathComponent("requests.log"), encoding: .utf8)
        #expect(!requests.contains("\"session/load\""))

        // Releasing idle sessions (e.g. app resigning active) gracefully closes and recycles the warm PID.
        let warmPid = try #require(pid_t(pids[0]))
        engine.releaseIdleSessions()
        for _ in 0..<100 where engine.hasWarmLink(for: chat) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!engine.hasWarmLink(for: chat))
        for _ in 0..<100 where kill(warmPid, 0) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(kill(warmPid, 0) != 0)
    }

    @Test func fourLevelProbeHotReloadProviderMismatchAndApiKeyQuota() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Misconfigured raw `codex` binary reports MissingBinary with install-codex-acp.sh guidance.
        let rawCodex = root.appendingPathComponent("codex")
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: rawCodex])
        defer { engine.shutdown() }

        let missingProbe = await engine.probeEndpoint(for: .codex)
        #expect(missingProbe.health == .missingBinary)
        #expect(missingProbe.detail?.contains("install-codex-acp.sh") == true)

        // 2. Broken adapter reports HandshakeFailed with redacted stderr diagnostic.
        let adapter = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        if test -f fail_handshake; then
            echo "fatal: OPENAI_API_KEY=sk-secret-value-123456 failed handshake" >&2
            exit 1
        fi
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentInfo":{"name":"@agentclientprotocol/codex-acp","version":"2.16.1"},"agentCapabilities":{"loadSession":true,"quota":{},"promptCapabilities":{"image":true,"embeddedContext":true},"sessionCapabilities":{"list":{},"close":{},"rewind":{},"fork":{}}},"_meta":{"sessionRead":{"supported":true},"steering":{"supported":true},"jetbrains":{"air":{"version":1,"capabilities":["sessionIndex","sessionArchive"]}}}}}' ;;
            *"authentication/status"*)
                if test -f unauth; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"type":"unauthenticated"}}'
                elif test -f apikey_mode; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"type":"api-key"}}'
                else
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"type":"chat-gpt","email":"dev@example.com"}}'
                fi ;;
            *"quota/status"*)
                if test -f apikey_mode; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"pools":[]}}'
                else
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"pools":[{"poolId":"codex","meters":[{"window":"PT5H","usedPercent":15,"resetsAt":"2026-12-24T16:00:00Z"},{"window":"P7D","usedPercent":30,"resetsAt":"2026-12-29T00:00:00Z"}]}]}}'
                fi ;;
            *"session/list"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-provider","cwd":"'"$PWD"'","updatedAt":"1"}]}}' ;;
            *"_session/read"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-provider","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"old"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-provider","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"answer"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"session/load"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32600,"message":"Invalid request","data":{"reason":"model_provider_mismatch","sessionId":"cx-provider","modelProvider":"azure","currentModelProvider":"openai"}}}' ;;
            *"session/new"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-live","configOptions":[{"id":"model","category":"model","currentValue":"gpt-5","options":[{"value":"gpt-5","name":"GPT-5"}]}]}}' ;;
            *"session/prompt"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-live","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hot-reload-ok"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"session/close"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: adapter, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: adapter.path)

        let failFlag = root.appendingPathComponent("fail_handshake")
        try Data().write(to: failFlag)
        let brokenReload = await engine.reloadEndpoint(adapter, for: .codex)
        #expect(!brokenReload.deferred && brokenReload.probe.health == .handshakeFailed)
        #expect(brokenReload.probe.detail?.contains("sk-secret-value-123456") == false)
        try FileManager.default.removeItem(at: failFlag)

        // 3. NeedsLogin via sessionless authentication/status distinguishes ChatGPT login & API Key.
        let unauthFlag = root.appendingPathComponent("unauth")
        try Data().write(to: unauthFlag)
        let unauthProbe = await engine.probeEndpoint(for: .codex)
        #expect(unauthProbe.health == .needsLogin)
        #expect(unauthProbe.detail?.contains("codex login") == true)
        #expect(unauthProbe.detail?.contains("OPENAI_API_KEY") == true)
        try FileManager.default.removeItem(at: unauthFlag)

        // 4. Hot-reload into Ready state populates capabilities, catalog, and works without app restart.
        let readyReload = await engine.reloadEndpoint(adapter, for: .codex)
        #expect(!readyReload.deferred && readyReload.probe.health == .ready)
        #expect(readyReload.probe.agentVersion == "2.16.1")
        #expect(readyReload.probe.detail?.contains("ChatGPT") == true)
        for expectedCap in ["无锁历史读取", "原生归档", "运行中插话", "原地回退", "会话分叉", "配额查询", "Chrome 协同"] {
            #expect(readyReload.probe.capabilities.contains(expectedCap))
        }
        #expect(store.agentCatalogs[.codex]?.models.first?.id == "gpt-5")

        // Send a message right after hot-reload without restarting the app.
        let liveChat = store.current
        liveChat.draft = "verify hot reload"
        engine.send(liveChat)
        for _ in 0..<400 where liveChat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(liveChat.blocks == [.prompt("verify hot reload", []), .prose("hot-reload-ok")])

        // 5. Quota calibration: subscription dual windows vs API Key pay-as-you-go empty pools.
        let quotaModel = QuotaModel(engine: engine)
        await quotaModel.refresh()
        #expect(quotaModel.pools[.codex]?.first?.fiveHour?.remaining == 0.85)
        #expect(quotaModel.pools[.codex]?.first?.weekly?.remaining == 0.70)

        let apiKeyFlag = root.appendingPathComponent("apikey_mode")
        try Data().write(to: apiKeyFlag)
        await quotaModel.refresh()
        #expect(quotaModel.pools[.codex] == nil)
        #expect(quotaModel.messages[.codex] == "当前账号采用 API 按量计费，无固定周期额度上限")

        // 6. Cross-Model-Provider resume keeps _session/read history readable and preserves draft on send.
        let mismatchChat = try #require(store.chats.first { $0.native?.sessionId == "cx-provider" })
        await engine.sync(mismatchChat)
        #expect(mismatchChat.blocks == [.prompt("old", []), .prose("answer")])
        let draftFile = root.appendingPathComponent("spec.md")
        try "spec".write(to: draftFile, atomically: true, encoding: .utf8)
        mismatchChat.draft = "尝试跨服务商续接"
        mismatchChat.files = [draftFile.path]
        engine.send(mismatchChat)
        for _ in 0..<400 where mismatchChat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!mismatchChat.running)
        #expect(mismatchChat.draft == "尝试跨服务商续接" && mismatchChat.files == [draftFile.path])
        #expect(mismatchChat.blocks.contains {
            if case let .note(text) = $0 {
                return text.contains("另一模型服务商（azure）") && text.contains("只读查看")
            }
            return false
        })
    }

    @Test func speedTiersAndCustomPermissionProfilesPersistAndSyncViaACP() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        model="gpt-5"
        effort="high"
        speed="off"
        mode="workspace-write"
        config_json() {
            if [ "$model" = "gpt-5-mini" ]; then
                speed_opts='[{"value":"off","name":"Standard","description":"Default speed"},{"value":"fast","name":"Fast","description":"1.5x speed, increased usage"}]'
            else
                speed_opts='[{"value":"off","name":"Standard","description":"Default speed"},{"value":"fast","name":"Fast","description":"1.5x speed, increased usage"},{"value":"ultrafast","name":"Ultrafast","description":"Fastest responses"}]'
            fi
            printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gpt-5","name":"GPT-5"},{"value":"gpt-5-mini","name":"GPT-5 Mini"}]},{"id":"reasoning_effort","category":"thought_level","currentValue":"%s","options":[{"value":"medium","name":"Medium"},{"value":"high","name":"High"}]},{"id":"fast-mode","category":"speed","currentValue":"%s","options":%s},{"id":"mode","category":"mode","currentValue":"%s","options":[{"value":"read-only","name":"Read-only","description":"Ask before edits"},{"value":"workspace-write","name":"Workspace access","description":"Edit workspace files"},{"value":"permission-profile:ci-safe","name":"CI Safe Sandbox","description":"Allow read/test commands inside workspace only"},{"value":"permission-profile:raw-only","name":"permission-profile:raw-only"}]}]' "$model" "$effort" "$speed" "$speed_opts" "$mode"
        }
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames.log
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{},"close":{}}}}}' ;;
            *"session/list"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}' ;;
            *"session/new"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-cfg","configOptions":'"$(config_json)"'}}' ;;
            *"session/set_config_option"*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "model" ]; then
                    model="$val"
                    if [ "$model" = "gpt-5-mini" ] && [ "$speed" = "ultrafast" ]; then speed="off"; fi
                fi
                if [ "$cfg" = "reasoning_effort" ]; then effort="$val"; fi
                if [ "$cfg" = "fast-mode" ]; then
                    if [ "$model" = "gpt-5-mini" ] && [ "$val" = "ultrafast" ]; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32602,"message":"Unsupported speed"}}'
                        continue
                    fi
                    speed="$val"
                fi
                if [ "$cfg" = "mode" ]; then mode="$val"; fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"configOptions":'"$(config_json)"'}}' ;;
            *"session/prompt"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cfg","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"configured"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"session/close"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let dbURL = root.appendingPathComponent("cfg.db")
        let store = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        await engine.start(autoSync: false)
        let catalog = try #require(store.agentCatalogs[.codex])
        #expect(catalog.speedConfigId == "fast-mode")
        #expect(catalog.speedOptions(for: "gpt-5").levels.map(\.value) == ["off", "fast", "ultrafast"])
        #expect(catalog.speedOptions(for: "gpt-5-mini").levels.map(\.value) == ["off", "fast"])

        // 1. ModelEffortPicker builds Speed submenu and selects Ultrafast.
        let chat = store.current
        let modelTarget = ModelConfigActionTarget(chat: chat)
        let modelMenu = ModelEffortPicker.buildMenu(
            chat: chat,
            catalog: catalog,
            summaryTitle: "GPT-5",
            target: modelTarget
        )
        let speedMenuItem = try #require(modelMenu.items.last)
        #expect(speedMenuItem.title.hasPrefix("响应速度"))
        let speedSubmenu = try #require(speedMenuItem.submenu)
        #expect(speedSubmenu.items.map(\.title) == ["Standard  默认", "Fast", "Ultrafast"])
        #expect(speedSubmenu.items[1].toolTip == "1.5x speed, increased usage")
        if let ultrafastChoice = speedSubmenu.items[2].representedObject as? ModelMenu.SpeedChoice {
            ultrafastChoice.apply(to: chat)
        }
        #expect(chat.speed == "ultrafast" && chat.speedName == "Ultrafast")

        // 2. AccessModePicker groups `permission-profile:*` under "自定义权限配置" without raw prefix leak.
        let modeTarget = AccessModeActionTarget(chat: chat)
        let modeMenu = AccessModePicker.buildMenu(
            chat: chat,
            catalog: catalog,
            summaryTitle: "工作区读写",
            target: modeTarget
        )
        #expect(modeMenu.items.contains { $0.isSectionHeader && $0.title == "自定义权限配置" })
        let ciSafeItem = try #require(modeMenu.items.first { $0.title == "CI Safe Sandbox" })
        #expect(ciSafeItem.toolTip == "Allow read/test commands inside workspace only")
        // Even if adapter sends raw id as name, localizedTitle strips `permission-profile:` prefix.
        #expect(modeMenu.items.contains { $0.title == "raw-only" })
        #expect(!modeMenu.items.contains { $0.title.contains("permission-profile:") })
        modeTarget.selectMode(ciSafeItem)
        #expect(chat.modeId == "permission-profile:ci-safe")

        // 3. Send applies both `fast-mode=ultrafast` and `mode=permission-profile:ci-safe` over ACP and persists to SQLite.
        chat.draft = "run with ultrafast and profile"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running && chat.blocks.contains(.prose("configured")))
        #expect(chat.speed == "ultrafast" && chat.modeId == "permission-profile:ci-safe")

        let frames = try String(contentsOf: root.appendingPathComponent("frames.log"), encoding: .utf8)
        #expect(frames.contains("\"configId\":\"fast-mode\"") && frames.contains("\"value\":\"ultrafast\""))
        #expect(frames.contains("\"configId\":\"mode\"") && frames.contains("\"value\":\"permission-profile:ci-safe\""))

        // Reopen SQLite workspace and verify speed & permission-profile survived restart.
        let reopened = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        let restoredChat = try #require(reopened.chats.first { $0.id == chat.id })
        #expect(restoredChat.speed == "ultrafast")
        #expect(restoredChat.modeId == "permission-profile:ci-safe")

        // 4. Switching to GPT-5 Mini (which doesn't support Ultrafast) automatically falls back to supported speed.
        let miniMenu = ModelMenu(chat: chat, catalog: catalog)
        let miniChoice = try #require(miniMenu.main.last?.choices.first)
        miniChoice.apply(to: chat)
        #expect(chat.modelId == "gpt-5-mini")
        #expect(chat.speed == "off")
    }

    @Test func slashCommandsInputHintsExplicitClearSkillTriggerAndReviewPersistence() async throws {
        // 1. Verify Codex command classification, ACP input.hint preservation, fallback hints, and `/$<skill>` insertion.
        let acpCommands = [
            SlashCommandItem(name: "status", description: "Display status"),
            SlashCommandItem(name: "mcp", description: "MCP servers", inputHint: "[reconnect]"),
            SlashCommandItem(name: "compact", description: "Summarize conversation"),
            SlashCommandItem(name: "review", description: "Review changes", inputHint: "optional review instructions"),
            SlashCommandItem(name: "review-branch", description: "Review branch", inputHint: "branch name"),
            SlashCommandItem(name: "review-commit", description: "Review commit", inputHint: "commit sha"),
            SlashCommandItem(name: "goal", description: "Set goal", inputHint: "[<objective>|clear|pause|resume]"),
            SlashCommandItem(name: "$taste-design", description: "ACP reported skill")
        ]
        let localSkills = [
            SlashCommandItem(name: "taste-design", description: "Duplicate local copy"),
            SlashCommandItem(name: "local-only-skill", description: "Project .agents/skills item")
        ]
        let sections = SkillCatalog.groupedSections(
            agent: .codex,
            chatCommands: acpCommands,
            catalogCommands: [],
            localSkills: localSkills
        )
        #expect(sections.commands.map(\.name) == ["status", "mcp", "compact", "review", "review-branch", "review-commit", "goal"])
        // Deduplicates `$taste-design` against `taste-design` and preserves `local-only-skill`.
        #expect(sections.skills.map(\.name) == ["$taste-design", "local-only-skill"])
        // Both ACP and local skills insert `/$<skill> ` trigger syntax for codex-acp.
        #expect(SkillCatalog.insertionDraft(for: sections.skills[0], agent: .codex) == "/$taste-design ")
        #expect(SkillCatalog.insertionDraft(for: sections.skills[1], agent: .codex) == "/$local-only-skill ")
        #expect(SkillCatalog.insertionDraft(for: sections.commands[4], agent: .codex) == "/review-branch ")

        // Parameter hint context works for both ACP `input.hint` and fallback `/compact` hint.
        let branchHint = SkillCatalog.activeCommandContext(
            in: "/review-branch ",
            agent: .codex,
            chatCommands: acpCommands,
            catalogCommands: []
        )
        #expect(branchHint?.argumentHint == "branch name")
        let compactHint = SkillCatalog.activeCommandContext(
            in: "/compact ",
            agent: .codex,
            chatCommands: acpCommands,
            catalogCommands: []
        )
        #expect(compactHint?.argumentHint == "[可选压缩重点]")

        // Ephemeral vs persistent routing boundaries.
        for ephemeral in ["/status", "/mcp", "/mcp reconnect", "/skills", "/compact", "/rename foo", "/logout", "/plan", "/goal", "/goal pause", "/goal clear", "/review-branch", "/review-commit"] {
            #expect(SkillCatalog.isEphemeralSlashCommand(ephemeral, for: .codex))
        }
        for persistent in ["/review", "/review focus on concurrency", "/review-branch main", "/review-commit a1b2c3d", "/goal ship V2", "/goal resume", "/plan refactor module", "/$taste-design polish UI"] {
            #expect(!SkillCatalog.isEphemeralSlashCommand(persistent, for: .codex))
        }

        // 2. End-to-end ACP verification: `/mcp reconnect` stays ephemeral, `/review-branch main` & `/goal` persist
        // in transcript and reconcile cleanly, and explicit empty `availableCommands: []` clears chat.availableCommands.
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
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}},"_meta":{"sessionRead":{"supported":true}}}}' ;;
            *"session/list"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-cmd","cwd":"'"$PWD"'","updatedAt":"2"}]}}' ;;
            *"session/new"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-cmd"}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"mcp","description":"MCP","input":{"hint":"[reconnect]"}},{"name":"review-branch","description":"Review","input":{"hint":"branch name"}}]}}}' ;;
            *"/mcp reconnect"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Reconnected 1 MCP server."}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"/review-branch main"*)
                printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"### Review Report\nNo regressions against main."}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"available_commands_update","availableCommands":[]}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"_session/read"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"/review-branch main"}}}}'
                printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-cmd","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"### Review Report\nNo regressions against main."}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current
        chat.draft = "/mcp reconnect"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks.isEmpty)
        #expect(chat.commandOutput?.text.contains("Reconnected 1 MCP server.") == true)
        #expect(chat.availableCommands.map(\.name) == ["mcp", "review-branch"])
        #expect(chat.availableCommands[1].inputHint == "branch name")

        chat.draft = "/review-branch main"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.commandOutput == nil)
        #expect(chat.blocks == [
            .prompt("/review-branch main", []),
            .prose("### Review Report\nNo regressions against main.")
        ])
        // Explicit empty available_commands_update cleared chat.availableCommands!
        #expect(chat.availableCommands.isEmpty)

        await engine.refreshSidebar(for: .codex)
        await engine.sync(chat)
        #expect(chat.syncError == nil)
        #expect(chat.blocks == [
            .prompt("/review-branch main", []),
            .prose("### Review Report\nNo regressions against main.")
        ])
    }

    @Test func permissionScopesRejectVsCancelAndLosslessMidTurnSteering() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let gate = root.appendingPathComponent("continue-steer")
        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames.log
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{},"close":{}}},"_meta":{"sessionRead":{"supported":true},"steering":{"supported":true}}}}' ;;
            *"session/list"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-steer","cwd":"'"$PWD"'","updatedAt":"2"}]}}' ;;
            *"session/new"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-steer"}}' ;;
            *"session/prompt"*'"perm-test"'*)
                echo '{"jsonrpc":"2.0","id":91,"method":"session/request_permission","params":{"sessionId":"cx-steer","toolCall":{"toolCallId":"cmd-1","kind":"execute","title":"Run cargo test and fetch api.github.com","rawInput":{"host":"api.github.com"}},"options":[{"optionId":"allow_once","name":"Yes, proceed","kind":"allow_once"},{"optionId":"allow_for_session","name":"Yes, and don'\''t ask again for this session","kind":"allow_always"},{"optionId":"accept_execpolicy_amendment","name":"Yes, and don'\''t ask again for commands that start with `cargo test`","kind":"allow_always"},{"optionId":"apply_network_policy_amendment:0","name":"Yes, and allow this host in the future","kind":"allow_always"},{"optionId":"cancel","name":"No, and tell Codex what to do differently","kind":"reject_once"}]}}'
                IFS= read -r perm_reply
                printf '%s\n' "$perm_reply" >> perm_replies.log
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Respecting decline without aborting turn."}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"session/prompt"*'"steer-test"'*)
                echo "$$" >> steer_pids.log
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"working-part-1"}}}}'
                while [ ! -f continue-steer ]; do
                    if IFS= read -r mid; then
                        printf '%s\n' "$mid" >> frames.log
                        mid_id=$(printf '%s' "$mid" | sed -E 's/.*"id":([0-9]+).*/\1/')
                        case "$mid" in
                        *"_session/steering"*)
                            echo "$$" >> steer_pids.log
                            touch continue-steer
                            echo '{"jsonrpc":"2.0","id":'"$mid_id"',"result":{"outcome":"injected"}}' ;;
                        esac
                    fi
                done
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"absorbed-steer-part-2"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *"_session/read"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"perm-test"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Respecting decline without aborting turn."}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"steer-test"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"working-part-1"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"请顺便加上单元测试"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-steer","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"absorbed-steer-part-2"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"session/close"*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current

        // 1. Structured permission scopes + selecting `Cancel` (reject_once) sends `selected` without cancelling turn.
        chat.draft = "perm-test"
        engine.send(chat)
        for _ in 0..<400 where !chat.waiting { try await Task.sleep(for: .milliseconds(10)) }
        let pending: PendingDecision = try #require(chat.blocks.compactMap {
            if case let .pendingDecision(d) = $0 { return d }
            return nil
        }.first)
        try #require(pending.options.count == 5)
        #expect(pending.options[0].scopeLabel == "仅本次有效" && !pending.options[0].modifiesPersistentRules)
        #expect(pending.options[1].scopeLabel == "仅本会话有效" && !pending.options[1].modifiesPersistentRules)
        #expect(pending.options[2].scopeLabel == "写入持久命令前缀规则"
                && pending.options[2].scopeTarget == "cargo test"
                && pending.options[2].modifiesPersistentRules)
        #expect(pending.options[3].scopeLabel == "写入持久网络域名规则"
                && pending.options[3].scopeTarget == "api.github.com"
                && pending.options[3].modifiesPersistentRules)
        #expect(pending.options[4].optionId == "cancel" && !pending.options[4].modifiesPersistentRules)

        // Choose the `Cancel` reject option: must reply `{"outcome":"selected","optionId":"cancel"}` and let turn complete!
        engine.answer(pending.options[4].label, in: chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running)
        #expect(chat.blocks.contains(.prose("Respecting decline without aborting turn.")))
        let permReply = try String(contentsOf: root.appendingPathComponent("perm_replies.log"), encoding: .utf8)
        #expect(permReply.contains("\"outcome\":\"selected\"") && permReply.contains("\"optionId\":\"cancel\""))

        // 2. Mid-turn `_session/steering` injects without `session/cancel` or killing the PID, and reconciles cleanly.
        chat.draft = "steer-test"
        engine.send(chat)
        for _ in 0..<400 where !chat.blocks.contains(.prose("working-part-1")) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(engine.canSteer(for: chat))

        chat.draft = "请顺便加上单元测试"
        engine.interject(chat)
        #expect(chat.draft.isEmpty && chat.pendingInterjection == nil)

        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running)
        #expect(FileManager.default.fileExists(atPath: gate.path))
        #expect(chat.blocks.contains(.prompt("请顺便加上单元测试", [])))
        #expect(chat.blocks.contains(.prose("absorbed-steer-part-2")))

        let frames = try String(contentsOf: root.appendingPathComponent("frames.log"), encoding: .utf8)
        #expect(frames.contains("\"_session/steering\""))
        #expect(!frames.contains("\"session/cancel\""))
        let steerPids = try String(contentsOf: root.appendingPathComponent("steer_pids.log"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        #expect(steerPids.count == 2 && Set(steerPids).count == 1)

        // Sync via `_session/read` reconciles the steered mid-turn user prompt 1:1 with zero mismatch.
        await engine.refreshSidebar(for: .codex)
        await engine.sync(chat)
        #expect(chat.syncError == nil)
    }

    @Test func workspaceLocationResolutionAndWebSearchSourcesEnforceSafety() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        let srcDir = root.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let swiftFile = srcDir.appendingPathComponent("Feature.swift")
        try "let value = 42\n".write(to: swiftFile, atomically: true, encoding: .utf8)
        let fakeApp = root.appendingPathComponent("Evil.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)
        let bundleBin = fakeApp.appendingPathComponent("run")
        try "echo bad".write(to: bundleBin, atomically: true, encoding: .utf8)

        // Relative and absolute workspace paths with line ranges resolve cleanly
        let relLink = try #require(WorkspaceFileLink.resolveLocation("src/Feature.swift:12-18", workspaceRoot: root.path))
        #expect(relLink.relativePath == "src/Feature.swift")
        #expect(relLink.startLine == 12 && relLink.endLine == 18)
        #expect(relLink.copyableReference == "src/Feature.swift:12-18")

        let absLink = try #require(WorkspaceFileLink.resolveLocation("\(swiftFile.path):7", workspaceRoot: root.path))
        #expect(absLink.copyableReference == "src/Feature.swift:7")

        // Outside-workspace paths and .app bundles are strictly rejected
        #expect(WorkspaceFileLink.resolveLocation("/etc/hosts:1", workspaceRoot: root.path) == nil)
        #expect(WorkspaceFileLink.resolveLocation(bundleBin.path, workspaceRoot: root.path) == nil)

        // Web search sources keep only safe https:// links and deduplicate
        let searchTool = ToolItem(
            id: "ws-1",
            kind: .search,
            title: "Web search: ACP subagents",
            status: .completed,
            media: [
                MediaPayload(kind: .resourceLink, mimeType: "text/html", name: "ACP Spec", uri: "https://agentclientprotocol.com/protocol/v1"),
                MediaPayload(kind: .resourceLink, mimeType: "text/html", name: "Insecure", uri: "http://insecure.example.com/doc"),
                MediaPayload(kind: .resourceLink, mimeType: "text/html", name: "Local File", uri: "file:///etc/passwd"),
            ],
            rawInputJSON: #"{"action":{"type":"openPage","url":"https://agentclientprotocol.com/protocol/v1"}}"#,
            rawOutputJSON: #"{"results":[{"title":"Codex ACP Docs","url":"https://developers.openai.com/codex"},{"title":"Script","url":"javascript:alert(1)"}]}"#,
            detail: "See also https://github.com/agentclientprotocol/codex-acp."
        )
        let urls = searchTool.webSearchSources.map(\.url.absoluteString)
        #expect(urls == [
            "https://agentclientprotocol.com/protocol/v1",
            "https://developers.openai.com/codex",
            "https://github.com/agentclientprotocol/codex-acp"
        ])
        #expect(searchTool.webSearchSources.first?.title == "ACP Spec")
    }

    @Test func subagentCancelBackgroundTaskStopRewindForkAndStandardArchive() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        active_prompt_id=""
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames.log
            id=$(printf '%s' "$line" | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
            case "$line" in
            *"\"initialize\""*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentInfo":{"name":"@agentclientprotocol/codex-acp","version":"2.16.1"},"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{},"close":{},"fork":{},"archive":{}}},"_meta":{"sessionRead":{"supported":true},"steering":{"supported":true}}}}' ;;
            *"\"session/list\""*)
                if printf '%s' "$line" | grep -q '"archived":"only"'; then
                    if [ -f is_archived ]; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-p2","cwd":"'"$PWD"'","title":"P2 Session"}]}}'
                    else
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}'
                    fi
                else
                    if [ -f is_archived ]; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}'
                    else
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-p2","cwd":"'"$PWD"'","title":"P2 Session"}]}}'
                    fi
                fi ;;
            *"\"session/new\""*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-p2"}}' ;;
            *"\"session/load\""*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-p2"}}' ;;
            *"\"session/prompt\""*)
                active_prompt_id="$id"
                if printf '%s' "$line" | grep -q 'turn-1-question'; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"agent_message_chunk","messageId":"a1","content":{"type":"text","text":"turn-1-answer"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"cursor_update","cursorId":"after:t1","capabilities":{"fork":{}},"anchor":{"position":"after"}}}}'
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}'
                else
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"cursor_update","cursorId":"before:t2","capabilities":{"fork":{},"rewind":{}},"anchor":{"position":"before"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"subagent_update","sessionId":"sub-explorer","title":"Explorer","description":"Researcher","state":{"state":"working"},"capabilities":{"cancel":{}}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sub-explorer","update":{"sessionUpdate":"tool_call","toolCallId":"st-1","title":"Inspecting ACP router","kind":"read","status":"in_progress"}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"subagent_update","sessionId":"sub-reviewer","title":"Reviewer","description":"Auditor","state":{"state":"idle","stopReason":"end_turn"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"async_task_spawned","asyncTaskId":"bg-watch-1","name":"pnpm watch","canStop":true}}}'
                fi ;;
            *"\"session/cancel\""*)
                printf '%s\n' "$line" >> cancel.log
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"subagent_update","sessionId":"sub-explorer","state":{"state":"idle","stopReason":"cancelled"},"capabilities":{"cancel":null}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"agent_message_chunk","messageId":"a2","content":{"type":"text","text":"turn-2-answer-after-child-cancel"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"cursor_update","cursorId":"after:t2","capabilities":{"fork":{}},"anchor":{"position":"after"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$active_prompt_id"',"result":{"stopReason":"end_turn"}}' ;;
            *"\"_session/async_task/stop\""*)
                printf '%s\n' "$line" >> bg_stop.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopped":true}}' ;;
            *"\"session/fork\""*)
                printf '%s\n' "$line" >> fork.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"cx-p2-fork"}}' ;;
            *"\"session/rewind\""*)
                printf '%s\n' "$line" >> rewind.log
                touch is_rewound
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"session_rewound","cursorId":"before:t2"}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"\"_session/read\""*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"user_message_chunk","messageId":"u1","content":{"type":"text","text":"turn-1-question"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"agent_message_chunk","messageId":"a1","content":{"type":"text","text":"turn-1-answer"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"cursor_update","cursorId":"after:t1","capabilities":{"fork":{}},"anchor":{"position":"after"}}}}'
                if [ ! -f is_rewound ]; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"user_message_chunk","messageId":"u2","content":{"type":"text","text":"turn-2-question"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"cursor_update","cursorId":"before:t2","capabilities":{"fork":{},"rewind":{}},"anchor":{"position":"before"}}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-p2","update":{"sessionUpdate":"agent_message_chunk","messageId":"a2","content":{"type":"text","text":"turn-2-answer-after-child-cancel"}}}}'
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"\"session/archive\""*)
                touch is_archived
                printf '%s\n' "$line" >> std_archive.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"\"session/unarchive\""*)
                rm -f is_archived
                printf '%s\n' "$line" >> std_archive.log
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *"\"session/close\""*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *) exit 1 ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        let projectName = root.lastPathComponent
        store.newChat(in: projectName, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        let chat = store.current

        // Turn 1: establishes session and `after:t1` fork cursor
        chat.draft = "turn-1-question"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running && chat.canFork)

        // Turn 2: spawns 2 parallel subagents (`sub-explorer` working + cancellable, `sub-reviewer` completed) and 1 async background task
        chat.draft = "turn-2-question"
        engine.send(chat)
        var foundExplorer = false
        for _ in 0..<400 {
            if chat.blocks.contains(where: {
                if case let .tool(t) = $0, let sub = t.subagent {
                    return sub.sessionId == "sub-explorer" && sub.canCancel && sub.currentStep == "Inspecting ACP router"
                }
                return false
            }) {
                foundExplorer = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(foundExplorer)
        #expect(engine.activeBackgroundTasks(for: chat).map(\.taskId) == ["bg-watch-1"])

        // Cancel ONLY `sub-explorer` while keeping main session alive
        engine.cancelSubagent("sub-explorer", in: chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!chat.running)
        #expect(chat.blocks.contains(.prose("turn-2-answer-after-child-cancel")))
        let cancelLog = try String(contentsOf: root.appendingPathComponent("cancel.log"), encoding: .utf8)
        #expect(cancelLog.contains("\"sub-explorer\"") && !cancelLog.contains("\"cx-p2\""))

        // Stop ACP background terminal task via protocol (`_session/async_task/stop`)
        let stoppedTask = await engine.stopBackgroundTask("bg-watch-1", in: chat)
        #expect(stoppedTask)
        #expect(engine.activeBackgroundTasks(for: chat).isEmpty)

        // Inspect recorded prompt cursors across turns
        let rawTurns = TurnGrouping.split(chat.blocks)
        try #require(rawTurns.count == 2)
        let t1Prompt = try #require(rawTurns[0].prompt)
        let t2Prompt = try #require(rawTurns[1].prompt)
        #expect(t1Prompt.cursor?.forkCursorId == "after:t1")
        #expect(t2Prompt.cursor?.rewindCursorId == "before:t2")
        #expect(t2Prompt.cursor?.forkCursorId == "after:t2")

        // Fork from Turn 1 (`after:t1`): creates new conversation in same project with Turn 1 prefix & selects it
        let forkErr = await engine.forkSession(
            from: chat,
            upToBlockCount: rawTurns[0].endBlockIndex,
            cursorID: "after:t1",
            prefillDraft: nil
        )
        #expect(forkErr == nil)
        let forkedChat = store.current
        #expect(forkedChat.id != chat.id)
        #expect(forkedChat.project == projectName)
        #expect(forkedChat.title.hasSuffix("（分叉）"))
        #expect(forkedChat.native?.sessionId == "cx-p2-fork")
        #expect(TurnGrouping.split(forkedChat.blocks).count == 1)

        // Rewind original chat at Turn 2 (`before:t2`): truncates Turn 2, restores draft, and reconciles cleanly via `_session/read`
        store.current = chat
        let rewindErr = await engine.rewindAndEdit(
            fromPromptBlockAt: t2Prompt.blockIndex,
            cursorID: "before:t2",
            in: chat
        )
        #expect(rewindErr == nil)
        #expect(chat.draft == "turn-2-question")
        #expect(TurnGrouping.split(chat.blocks).count == 1)
        await engine.refreshSidebar(for: .codex)
        await engine.sync(chat)
        #expect(chat.syncError == nil && TurnGrouping.split(chat.blocks).count == 1)

        // Standard ACP archive priority (`session/archive`, `session/list { archived: "only" }`, `session/unarchive`)
        let native = try #require(chat.native)
        try await engine.archiveNativeSession(chatID: chat.id, native: native, for: .codex)
        let archivedEntries = try await engine.archivedHistory(for: .codex)
        #expect(archivedEntries.map(\.native.sessionId) == ["cx-p2"])
        try await engine.unarchiveNativeSession(native, for: .codex)
        let stdArchiveLog = try String(contentsOf: root.appendingPathComponent("std_archive.log"), encoding: .utf8)
        #expect(stdArchiveLog.contains("\"session/archive\"") && stdArchiveLog.contains("\"session/unarchive\""))
        #expect(!stdArchiveLog.contains("\"_session/archive\""))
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
