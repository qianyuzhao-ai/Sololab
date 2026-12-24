import Foundation
import Testing
@testable import Sololab

@MainActor struct StartupSyncTests {
    @Test func launchAnimationTracksConcurrentProvidersAndKeepsLastPose() {
        var progress = LaunchProgress(agents: [.agy, .codex], autoSync: true)
        progress.finish(.connecting, for: .agy)
        #expect(progress.stage == .connecting)
        progress.finishAll(for: .codex)
        #expect(progress.stage == .models)
        progress.finish(.models, for: .agy)
        #expect(progress.stage == .history)
        progress.finishAll(for: .agy)
        #expect(progress.stage == .history)

        var offline = LaunchProgress(agents: [.agy], autoSync: false)
        offline.finish(.connecting, for: .agy)
        offline.finish(.models, for: .agy)
        #expect(offline.stage == .models)

        var withQuota = LaunchProgress(agents: [.agy, .codex], autoSync: false, prefetchQuota: true)
        withQuota.finish(.connecting, for: .agy)
        withQuota.finish(.connecting, for: .codex)
        #expect(withQuota.stage == .models)
        withQuota.finish(.models, for: .agy)
        withQuota.finish(.models, for: .codex)
        #expect(withQuota.stage == .quota)
        withQuota.finish(.quota, for: .agy)
        #expect(withQuota.stage == .quota)
        withQuota.finish(.quota, for: .codex)
        #expect(withQuota.stage == .quota)
    }

    @Test(arguments: Agent.allCases)
    func onlyChangedRecentSessionsReplayAcrossActivationsAndRestarts(agent: Agent) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent(agent.acpBinaryName)
        let db = root.appendingPathComponent("state.db")
        let script = #"""
        #!/bin/sh
        case "$(basename "$0")" in
            agy) [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64 ;;
            grok) [ "$*" = "agent stdio" ] || exit 64 ;;
            codex-acp|pi-acp) [ "$#" -eq 0 ] || exit 64 ;;
            *) exit 64 ;;
        esac
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo init >> log
                result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*)
                # pi-acp applies the previous probe's cwd to global lists.
                if [ "$(basename "$0")" = pi-acp ] && [ -n "${probed:-}" ]; then
                    echo scoped-list >> log
                    exit 1
                fi
                version=3
                if test -f changed; then version=5; fi
                result='{"sessions":['
                for item in a:4 b:$version c:2 d:1; do
                    result="$result"'{"sessionId":"'${item%:*}'","title":"'${item%:*}'","cwd":"'"$PWD"'","updatedAt":"'${item#*:}'"},'
                done
                result="${result%,}]}" ;;
            *session/load*)
                key=$(printf '%s' "$line" | sed -E 's/.*"sessionId":"([^"]+)".*/\1/')
                echo "load $key" >> log
                if test "$key" = b && test -f fail; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32603,"message":"offline"}}'
                    continue
                fi
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"'"$key"'","update":{"sessionUpdate":"user_message_chunk","content":{"text":"first"}}}}'
                if test "$key" = b && test -f changed; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"b","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"updated"}}}}'
                fi
                result='{"sessionId":"'"$key"'","models":{"currentModelId":"cached-model"}}' ;;
            *session/new*)
                probed=1
                result='{"sessionId":"probe","models":{"currentModelId":"cached-model"}}' ;;
            *) echo unexpected >> log; exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        func events() throws -> [String] {
            try String(contentsOf: root.appendingPathComponent("log"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let engine = RustCoreEngineClient(store: store, endpoints: [agent: executable])
        await engine.start(autoSync: true)
        try #require(store.historyError == nil && store.launchStatus == nil)
        let initial = try events()
        let discovery = agent == .pi ? ["init", "init"] : ["init"]
        #expect(initial == discovery + ["init", "load a", "init", "load b", "init", "load c"])
        let chat = try #require(store.chats.first { $0.native?.sessionId == "b" })
        #expect(chat.agent == agent)
        #expect(chat.model == "cached-model" && chat.syncedAt == "3")
        store.current = chat
        chat.draft = "unsent"
        store.beginRenamingChat(chat)
        store.renamingChatDraft = "mine"
        store.commitRenamingChat()
        await engine.sync(chat)
        await engine.synchronizeRecent()
        #expect(try events() == initial)
        engine.shutdown()

        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        let second = RustCoreEngineClient(store: restored, endpoints: [agent: executable])
        defer { second.shutdown() }
        await second.start(autoSync: true)
        #expect(try events() == initial + discovery)
        let current = restored.current
        #expect(current.id == chat.id && current.draft == "unsent" && current.title == "mine")
        try Data().write(to: root.appendingPathComponent("changed"))
        try Data().write(to: root.appendingPathComponent("fail"))
        await second.synchronizeRecent()
        #expect(current.syncError == "offline" && current.syncedAt == "3")
        second.send(current)
        #expect(!current.running && current.draft == "unsent")
        #expect(current.blocks == [.prompt("first", [])])
        try FileManager.default.removeItem(at: root.appendingPathComponent("fail"))
        await second.sync(current, checkAccess: true)
        await second.synchronizeRecent()
        #expect(current.syncError == nil && current.syncedAt == "5")
        #expect(current.blocks == [.prompt("first", []), .prose("updated")])
        #expect(current.draft == "unsent" && current.title == "mine")
        #expect(try events() == initial + discovery + ["init", "load b", "init", "load b"])
    }

    @Test func unavailableCLIEndsLaunchAndPreservesDraft() async {
        let store = WorkbenchStore(chats: [])
        store.current.draft = "local"
        let engine = RustCoreEngineClient(store: store, executable: URL(fileURLWithPath: "/missing/agy"))
        defer { engine.shutdown() }
        await engine.start(autoSync: true)
        #expect(store.historyError != nil && store.launchStatus == nil)
        #expect(store.current.draft == "local" && !store.current.syncing)
    }

    @Test(arguments: ["catalog", "history"])
    func launchWaitsForBothCatalogAndReplay(blocked: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        gate() {
            touch "$1"
            while [ -f "block-$1" ]; do sleep 0.05; done
        }
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*) result='{"sessions":[{"sessionId":"recent","title":"recent","cwd":"'"$PWD"'","updatedAt":"1"}]}' ;;
            *session/new*)
                gate catalog
                result='{"sessionId":"probe","models":{"currentModelId":"default","availableModels":[{"modelId":"default","name":"Default"}]}}' ;;
            *session/load*)
                gate history
                result='{"sessionId":"recent","models":{"currentModelId":"other","availableModels":[{"modelId":"other","name":"Other"}]}}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = root.appendingPathComponent("block-" + blocked)
        try Data().write(to: gate)
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let startup = Task { await engine.start(autoSync: true) }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let ready = blocked == "history" ? store.agentCatalogs[.agy] != nil
                : store.chats.contains { $0.syncedAt == "1" }
            if ready && FileManager.default.fileExists(atPath: root.appendingPathComponent(blocked).path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(blocked).path))
        #expect(store.launchStatus == (blocked == "catalog" ? .models : .history))
        #expect((store.agentCatalogs[.agy] == nil) == (blocked == "catalog"))
        #expect(store.chats.contains { $0.syncedAt == "1" } == (blocked == "catalog"))
        try FileManager.default.removeItem(at: gate)
        await startup.value
        #expect(store.launchStatus == nil && store.historyError == nil)
        #expect(store.chats.contains { $0.syncedAt == "1" })
        #expect(store.agentCatalogs[.agy]?.currentModelId == "default")
        #expect(store.current.modelId == "default")
    }
}
