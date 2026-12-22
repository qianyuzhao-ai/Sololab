import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct ArchiveTests {
    @Test func codexNativeArchiveListReadUnarchiveAndErrorPreservation() async throws {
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
                if printf '%s' "$line" | grep -q '"sessionIndex"'; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}},"_meta":{"sessionRead":{"supported":true},"jetbrains":{"air":{"version":1,"capabilities":["sessionIndex","sessionArchive"]}}}}}'
                else
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}},"_meta":{"sessionRead":{"supported":true}}}}'
                fi
                ;;
            *"_session/archive"*)
                if test -f fail_archive; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32600,"message":"Invalid request","data":{"reason":"thread_active_writer"}}}'
                else
                    touch is_archived
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}'
                fi
                ;;
            *"_session/unarchive"*)
                rm -f is_archived
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}'
                ;;
            *"_session/read"*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-arch-1","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"归档前的问题"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-arch-1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"归档前的回答"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}'
                ;;
            *"session/list"*)
                if printf '%s' "$line" | grep -q '"archived":"archived"'; then
                    if test -f is_archived; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-arch-1","cwd":"'"$PWD"'","title":"Codex 原生归档会话","updatedAt":"2026-12-22T10:00:00.000Z"}]}}'
                    else
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}'
                    fi
                else
                    if test -f is_archived; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[]}}'
                    else
                        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"cx-arch-1","cwd":"'"$PWD"'","title":"Codex 原生归档会话","updatedAt":"2026-12-22T10:00:00.000Z"}]}}'
                    fi
                fi
                ;;
            *)
                echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32601,"message":"Method not found"}}'
                ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let dbURL = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        await engine.refreshSidebar(for: .codex)
        let codexChat = try #require(store.chats.first { $0.agent == .codex && $0.native?.sessionId == "cx-arch-1" })

        // 1. Failing native archive must preserve the chat and report the error.
        try Data().write(to: root.appendingPathComponent("fail_archive"))
        await store.archiveChatAsync(codexChat)
        #expect(store.storageError != nil)
        #expect(store.chats.contains { $0.id == codexChat.id })
        #expect(store.archivedLocalChats.isEmpty)
        store.storageError = nil

        // 2. Successful native archive removes chat from sidebar without creating a local hidden entry.
        try FileManager.default.removeItem(at: root.appendingPathComponent("fail_archive"))
        await store.archiveChatAsync(codexChat)
        #expect(store.storageError == nil)
        #expect(!store.chats.contains { $0.native?.sessionId == "cx-arch-1" })
        #expect(store.archivedLocalChats.isEmpty)

        // 3. Listing Codex archived sessions returns it via ACP.
        let archivedEntries = try await engine.archivedHistory(for: .codex)
        #expect(archivedEntries.count == 1)
        #expect(archivedEntries[0].native.sessionId == "cx-arch-1")
        #expect(archivedEntries[0].title == "Codex 原生归档会话")

        // 4. Previewing an archived Codex session reads its transcript via _session/read without unarchiving.
        let previewBlocks = try await engine.readArchivedHistory(archivedEntries[0].native, for: .codex)
        #expect(previewBlocks == [.prompt("归档前的问题", []), .prose("归档前的回答")])
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("is_archived").path))

        // 5. Unarchiving via ACP restores the session back into the sidebar.
        let restored = try await store.unarchiveNativeChat(archivedEntries[0], for: .codex)
        #expect(restored?.native?.sessionId == "cx-arch-1")
        #expect(store.chats.contains { $0.agent == .codex && $0.native?.sessionId == "cx-arch-1" })
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("is_archived").path))

        let afterUnarchive = try await engine.archivedHistory(for: .codex)
        #expect(afterUnarchive.isEmpty)
    }

    @Test func nonCodexChatsArchiveLocallySurviveRestartAndRestore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("local-archive.db")
        let store = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        store.addProject(root)

        let entry = HistoryEntry(
            native: NativeSession(sessionId: "agy-hide-1", cwd: root.path),
            title: "Antigravity 本地隐藏会话",
            updatedAt: "2026-12-22T09:00:00Z"
        )
        try store.mergeHistory([entry], for: .agy)
        let agyChat = try #require(store.chats.first { $0.agent == .agy && $0.native?.sessionId == "agy-hide-1" })
        agyChat.blocks = [.prompt("本地问题", []), .prose("本地回答")]
        agyChat.draft = "未发草稿"
        store.persist(agyChat)

        // Archiving an empty unsent chat must not clutter archivedLocalChats.
        let emptyChat = Conversation("新聊天", .agy, project: nil)
        store.archiveChat(emptyChat)
        #expect(store.archivedLocalChats.isEmpty)

        // Archiving an Antigravity chat hides it locally and preserves its full snapshot.
        store.archiveChat(agyChat)
        #expect(!store.chats.contains { $0.id == agyChat.id })
        #expect(store.archivedLocalChats.count == 1)
        #expect(store.archivedLocalChats[0].chat.title == "Antigravity 本地隐藏会话")

        // Survives restart and stays hidden across ACP session/list refresh.
        let reopened = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        try reopened.mergeHistory([entry], for: .agy)
        #expect(!reopened.chats.contains { $0.native?.sessionId == "agy-hide-1" })
        #expect(reopened.archivedLocalChats.count == 1)

        // Unarchiving restores full conversation content and removes it from archived list.
        let restored = try #require(reopened.unarchiveLocalChat(id: agyChat.id.uuidString))
        #expect(restored.title == "Antigravity 本地隐藏会话")
        #expect(restored.blocks == [.prompt("本地问题", []), .prose("本地回答")])
        #expect(restored.draft == "未发草稿")
        #expect(reopened.archivedLocalChats.isEmpty)
        #expect(reopened.chats.contains { $0.id == agyChat.id })

        // Restored chat persists across another restart.
        let finalStore = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil)
        #expect(finalStore.chats.contains { $0.id == agyChat.id })
        #expect(finalStore.archivedLocalChats.isEmpty)
    }
}
