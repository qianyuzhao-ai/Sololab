import Foundation
import Testing
@testable import Sololab

@MainActor struct QuotaTests {
    @Test func resetTimesPreserveLocalACPTimeAndConvertUTC() {
        let zone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = Date(timeIntervalSince1970: 0)
        #expect(QuotaReset("2026-12-22T16:48:00Z", timeZone: zone, now: now)?.short == "12/23 00:48")
        #expect(QuotaReset("2026-12-22T16:48:00.123Z", timeZone: zone, now: now)?.short == "12/23 00:48")
        let agy = QuotaReset("2026-12-27 15:24 CST", timeZone: zone, now: now)
        #expect(agy?.short == "12/27 15:24")
        #expect(agy?.full == "2026-12-27 15:24 CST")
        #expect(QuotaReset("1969-12-31T17:30:00Z", timeZone: zone, now: now)?.short == "今天 01:30")
        #expect(QuotaReset("1970-01-01 19:30 CST", timeZone: zone, now: now)?.short == "今天 19:30")
        #expect(QuotaReset("1971-01-01 19:30 CST", timeZone: zone, now: now)?.short == "01/01 19:30")
        #expect(QuotaReset(nil) == nil && QuotaReset(" ") == nil)
    }

    @Test(arguments: [true, false])
    func quotaOnlyUsesNegotiatedReadOnlyACPAndReplacesSnapshots(supportsUsage: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if supportsUsage { try Data().write(to: root.appendingPathComponent("supports-usage")) }
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        case "$#:$1" in
          0:) capabilities='{"quota":{}}' ;;
          1:acp) capabilities='{}' ;;
          *) exit 1 ;;
        esac
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
          case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":'"$capabilities"'}' ;;
            *session/new*)
              if [ "$1" != acp ] || [ -e opened ]; then touch unexpected; exit 1; fi
              touch opened
              echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"probe"}}'
              commands='[]'
              if [ -e supports-usage ]; then commands='[{"name":"usage"}]'; fi
              echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"other","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"usage"}]}}}'
              echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"probe","update":{"sessionUpdate":"available_commands_update","availableCommands":'"$commands"'}}}'
              continue ;;
            *session/prompt*'/usage'*'"sessionId":"probe"'*)
              if [ ! -e supports-usage ]; then touch unexpected; exit 1; fi
              printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"probe","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"### Quota\n- **Gemini Models**\n  - Five Hour Limit "}}}}'
              echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"other","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Remaining: 99%"}}}}'
              echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"probe","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Remaining: 42%"}}}}'
              result='{"stopReason":"end_turn"}' ;;
            *quota/status*)
              if [ "$capabilities" = '{}' ]; then touch unexpected; exit 1; fi
              if [ "$id" -eq 2 ]; then
                result='{"pools":[{"poolId":"codex","meters":[{"window":"P7D","usedPercent":25}]}]}'
              else
                result='{"pools":[]}'
              fi ;;
            *) touch unexpected; exit 1 ;;
          esac
          echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        let codex = root.appendingPathComponent("codex-acp")
        let agy = root.appendingPathComponent("agy")
        for file in [codex, agy] {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: codex, .agy: agy])
        defer { engine.shutdown() }
        let model = QuotaModel(engine: engine)
        await model.refresh()
        #expect(model.pools[.codex]?.first?.weekly?.remaining == 0.75)
        #expect(model.pools[.codex]?.first?.fiveHour == nil)
        if supportsUsage {
            #expect(model.pools[.agy]?.first?.fiveHour?.remaining == 0.42)
        } else {
            #expect(model.messages[.agy]?.contains("不支持") == true)
        }
        #expect(store.current.usage.isEmpty && store.current.blocks.isEmpty)
        #expect(model.messages[.grok] == nil && model.pools[.grok] == nil)
        #expect(model.visibleAgents == (supportsUsage ? [.codex, .agy] : [.codex]))
        await model.refresh()
        #expect(model.pools[.codex]?.isEmpty == true)
        #expect(model.visibleAgents == (supportsUsage ? [.agy] : []))
        #expect(model.messages[.codex]?.contains("未上报") == true)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
    }

    @Test func launchPrefetchesQuotaAndUsageForInstantViewingAndSkipsRedundantFetch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        case "$#:$1" in
          0:) capabilities='{"quota":{}}' ;;
          1:acp) capabilities='{}' ;;
          *) exit 1 ;;
        esac
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
          case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":'"$capabilities"'}' ;;
            *session/new*)
              echo "new:$1" >> log
              echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"probe","models":{"currentModelId":"default","availableModels":[{"modelId":"default","name":"Default"}]}}}'
              if [ "$1" = acp ]; then
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"probe","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"usage"}]}}}'
              fi
              continue ;;
            *session/prompt*'/usage'*'"sessionId":"probe"'*)
              echo "usage" >> log
              printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"probe","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"### Quota\n- **Gemini Models**\n  - Five Hour Limit Remaining: 80%\n  - Weekly Limit Remaining: 65%"}}}}'
              result='{"stopReason":"end_turn"}' ;;
            *quota/status*)
              echo "quota" >> log
              result='{"pools":[{"poolId":"codex","meters":[{"window":"PT5H","usedPercent":20},{"window":"P7D","usedPercent":35}]}]}' ;;
            *) touch unexpected; exit 1 ;;
          esac
          echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        let codex = root.appendingPathComponent("codex-acp")
        let agy = root.appendingPathComponent("agy")
        for file in [codex, agy] {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: codex, .agy: agy, .grok: root.appendingPathComponent("missing-grok")])
        defer { engine.shutdown() }
        let controller = QuotaController(store: store, engine: engine)

        let usageTask = Task { await controller.prefetchUsage() }
        await engine.start(
            autoSync: false,
            onCatalogReady: { agent in
                await controller.prefetchQuota(for: agent)
            },
            onAgentUnavailable: { agent, reason in
                controller.recordUnavailable(reason, for: agent)
            },
            beforeFinish: {
                await usageTask.value
                controller.finishLaunchPrefetch()
            }
        )

        #expect(store.launchStatus == nil)
        #expect(controller.model.pools[.codex]?.first?.fiveHour?.remaining == 0.8)
        #expect(controller.model.pools[.codex]?.first?.weekly?.remaining == 0.65)
        #expect(controller.model.pools[.agy]?.first?.fiveHour?.remaining == 0.8)
        #expect(controller.model.pools[.agy]?.first?.weekly?.remaining == 0.65)
        #expect(controller.model.messages[.grok] != nil)
        #expect(controller.model.updated != nil)
        #expect(controller.model.activity != nil)
        #expect(!controller.model.refreshing)

        func events() throws -> [String] {
            try String(contentsOf: root.appendingPathComponent("log"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }
        let afterLaunch = try events()
        // Antigravity reuses the catalog probe session instead of opening a second session/new.
        #expect(afterLaunch.filter { $0 == "new:acp" }.count == 1)
        #expect(afterLaunch.filter { $0 == "usage" }.count == 1)
        #expect(afterLaunch.filter { $0 == "quota" }.count == 1)

        // Opening the panel right after launch does not re-query ACP.
        await controller.model.refreshIfNeeded(snapshots: store.snapshotSamples)
        #expect(try events() == afterLaunch)

        // Completing a reply invalidates freshness so the next panel open refreshes.
        controller.markDirty()
        await controller.model.refreshIfNeeded(snapshots: store.snapshotSamples)
        let afterReply = try events()
        #expect(afterReply.filter { $0 == "usage" }.count == 2)
        #expect(afterReply.filter { $0 == "quota" }.count == 2)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
    }

    @Test func launchQuotaWaitTimeoutDoesNotCancelBackgroundFetch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
          case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"quota":{}}}' ;;
            *session/new*) result='{"sessionId":"probe"}' ;;
            *quota/status*)
              while [ -f block-quota ]; do sleep 0.05; done
              result='{"pools":[{"poolId":"codex","meters":[{"window":"P7D","usedPercent":10}]}]}' ;;
            *) exit 1 ;;
          esac
          echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        let codex = root.appendingPathComponent("codex-acp")
        try script.write(to: codex, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)
        let gate = root.appendingPathComponent("block-quota")
        try Data().write(to: gate)

        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: codex])
        defer { engine.shutdown() }
        let controller = QuotaController(store: store, engine: engine)

        await engine.start(
            autoSync: false,
            onCatalogReady: { agent in
                await controller.prefetchQuota(for: agent, timeout: .milliseconds(150))
            },
            beforeFinish: {
                controller.finishLaunchPrefetch()
            }
        )

        // Launch finished even though quota was blocked, and the fetch keeps running.
        #expect(store.launchStatus == nil)
        #expect(controller.model.refreshing)
        #expect(controller.model.pools[.codex] == nil)

        try FileManager.default.removeItem(at: gate)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && controller.model.refreshing {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!controller.model.refreshing)
        #expect(controller.model.pools[.codex]?.first?.weekly?.remaining == 0.9)
        #expect(controller.model.updated != nil)
    }
}
