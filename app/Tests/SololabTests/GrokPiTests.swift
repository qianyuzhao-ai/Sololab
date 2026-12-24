import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct GrokPiTests {
    @Test func newProvidersKeepTheirIdentityAcrossRestoreAndLocalArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("workspace.db")
        let store = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        let shared = HistoryEntry(native: NativeSession(sessionId: "same", cwd: root.path),
                                  title: "shared", updatedAt: "1")
        for agent in Agent.allCases { try store.mergeHistory([shared], for: agent) }
        let restored = WorkbenchStore.openWorkspace(at: path, legacy: nil)
        #expect(Set(restored.chats.map(\.agent)) == Set(Agent.allCases))
        for chat in restored.chats where chat.agent == .grok || chat.agent == .pi {
            restored.archiveChat(chat)
            try restored.mergeHistory([shared], for: chat.agent)
        }
        let archived = restored.archivedLocalChats.map { ArchivedChatItem(source: .local($0)) }
        #expect(Set(archived.map(\.agent)) == [.grok, .pi])
        #expect(Set(restored.chats.map(\.agent)) == [.agy, .codex])
    }

    @Test func piRejectsOrdinaryCLI() {
        let engine = Engine(executable: "/tmp/pi", provider: .pi)
        do {
            try engine.prepareCli()
            Issue.record("不应启动普通 Pi 入口")
        } catch HistoryError.Unavailable(let message) {
            #expect(message.contains("pi-acp"))
        } catch { Issue.record("意外错误 \(error)") }
    }

    @Test(arguments: [Agent.grok, .pi])
    func promptAndStatsAreIsolated(agent: Agent) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent(agent.acpBinaryName)
        let script = #"""
        #!/bin/sh
        case "$(basename "$0"):$*" in
          "grok:agent stdio") info='"_meta":{"grokShell":true}' ;;
          pi-acp:) info='"agentInfo":{"name":"pi-acp","version":"0.0.36"}' ;;
          *) exit 64 ;;
        esac
        message() {
          printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"'"$1"'"}}}}'
        }
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
          case "$line" in
          *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true},'"$info"'}' ;;
          *_x.ai/billing*)
            [ "$1" = agent ] || exit 1
            result='{"config":{"creditUsagePercent":42.5,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2026-12-28T08:00:00Z"}}}' ;;
          *session/new*)
            result='{"sessionId":"s","configOptions":[{"id":"model","currentValue":"m","options":[{"value":"m"}]}],"modes":{"currentModeId":"plan","availableModes":[{"id":"plan"}]}}'
            if [ "$#" -eq 0 ]; then
              result='{"sessionId":"s","_meta":{"piAcp":{"startupInfo":"Skills and Extensions"}},"configOptions":[{"id":"model","currentValue":"m","options":[{"value":"m"}]},{"id":"thought_level","currentValue":"high","options":[{"value":"high"}]}],"modes":{"currentModeId":"high","availableModes":[{"id":"high"}]}}'
              echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
              message "Skills and Extensions"
              echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"session"}]}}}'
              continue
            fi ;;
          *session/prompt*'"/session"'*)
            [ "$#" -eq 0 ] || exit 1
            if [ -z "$sent" ]; then
              message 'Tokens: in 10, out 20, cache read 30, cache write 40, total 100'
            else
              message 'Tokens: in 13, out 22, cache read 34, cache write 41, total 110'
            fi
            result='{"stopReason":"end_turn"}' ;;
          *session/prompt*'"hello"'*)
            sent=yes
            message ok
            result='{"stopReason":"end_turn"}'
            if [ "$1" = agent ]; then
              result='{"stopReason":"end_turn","_meta":{"totalTokens":110,"usage":{"inputTokens":8,"outputTokens":2,"cachedReadTokens":4,"totalTokens":10}}}'
            fi ;;
          *) exit 1 ;;
          esac
          echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, endpoints: [agent: executable])
        defer { engine.shutdown() }
        await engine.start(autoSync: false)
        let quota = QuotaModel(engine: engine)
        await quota.refresh()
        let catalog = try #require(store.agentCatalogs[agent])
        if agent == .pi {
            #expect(catalog.currentThoughtLevel == "high" && catalog.modes.isEmpty && catalog.currentModeId == nil)
            #expect(quota.visibleAgents.isEmpty && quota.messages[agent]?.contains("不支持") == true)
            let notice = try #require(quota.messages[agent])
            #expect(notice.contains("Pi") && notice.contains("上游模型") && notice.contains("账户周期配额"))
            #expect(quota.refreshHelp.contains(notice) && !quota.refreshHelp.contains("Pi · Pi"))
            quota.recordUnavailable("offline", for: .pi)
            #expect(!quota.refreshHelp.contains(notice) && quota.refreshHelp.contains("offline"))
        } else {
            #expect(catalog.currentModeId == "plan")
            let weekly = try #require(quota.pools[agent]?.first?.weekly)
            #expect(weekly.remaining == 0.575 && weekly.resetsAt == "2026-12-28T08:00:00Z")
        }
        store.selectAgent(agent)
        let chat = store.current
        chat.draft = "hello"
        engine.send(chat)
        for _ in 0..<400 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.blocks == [.prompt("hello", []), .prose("ok")])
        #expect(chat.piEnvironment == (agent == .pi ? "Skills and Extensions" : nil))
        #expect(chat.latestReplyPreview == "ok")
        #expect(chat.usage.count == 1)
        let turn = try #require(chat.usage.first)
        #expect(turn.total == 10 && turn.input == 8 && turn.cachedRead == 4 && turn.output == 2)
        let activity = QuotaActivity(store.usageSamples, now: .now)
        #expect(activity.month[.total] == 10 && activity.month.calls == 1)
        if agent == .pi {
            #expect(engine.hasWarmLink(for: chat))
            let previous = chat.native
            let other = root.appendingPathComponent("alternate-pi-acp")
            let alternate = #"""
            #!/bin/sh
            while IFS= read -r line; do
              id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
              case "$line" in
                *initialize*) result='{"protocolVersion":1,"agentInfo":{"name":"pi-acp","version":"0.0.36"},"authMethods":[{"id":"pi_terminal_login","type":"terminal"}]}' ;;
                *session/new*) result='{"sessionId":"other","configOptions":[]}' ;;
                *) exit 1 ;;
              esac
              echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
            done
            """#
            try alternate.write(to: other, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: other.path)
            let reload = await engine.reloadEndpoint(other, for: .pi)
            #expect(!reload.deferred && reload.probe.health == .needsLogin)
            #expect(reload.probe.detail?.contains("pi-acp --terminal-login") == true)
            #expect(!engine.hasWarmLink(for: chat) && chat.native == previous)
        }
    }
}
