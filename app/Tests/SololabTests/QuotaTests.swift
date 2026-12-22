import Foundation
import Testing
@testable import Sololab

@MainActor struct QuotaTests {
    @Test func quotaOnlyUsesNegotiatedReadOnlyACPAndReplacesSnapshots() async throws {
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
        #expect(model.messages[.agy]?.contains("不支持") == true)
        #expect(model.messages[.grok] == "尚未接入 ACP")
        await model.refresh()
        #expect(model.pools[.codex]?.isEmpty == true)
        #expect(model.messages[.codex]?.contains("未上报") == true)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
    }
}
