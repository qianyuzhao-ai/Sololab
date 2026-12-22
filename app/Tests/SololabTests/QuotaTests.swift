import Foundation
import Testing
@testable import Sololab

@MainActor struct QuotaTests {
    @Test func resetTimesPreserveLocalACPTimeAndConvertUTC() {
        let zone = TimeZone(secondsFromGMT: 8 * 3600)!
        #expect(QuotaReset("2026-12-22T16:48:00Z", timeZone: zone)?.short == "12/23 00:48")
        #expect(QuotaReset("2026-12-22T16:48:00.123Z", timeZone: zone)?.short == "12/23 00:48")
        let agy = QuotaReset("2026-12-27 15:24 CST", timeZone: zone)
        #expect(agy?.short == "12/27 15:24")
        #expect(agy?.full == "2026-12-27 15:24 CST")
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
}
