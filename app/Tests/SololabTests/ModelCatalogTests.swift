import Foundation
import Testing
@testable import Sololab

@MainActor struct ModelCatalogTests {
    @Test func startupLoadsCatalogAndSendAppliesSelectedModelAndThoughtLevelViaACP() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        model="gemini-4-neon"
        thought="high"
        config_json() {
            printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gemini-4-neon","name":"Gemini Neon"},{"value":"claude-opus-5-5","name":"Claude Opus 5.5"}]},{"id":"thought_level","category":"thought_level","currentValue":"%s","options":[{"value":"low","name":"Low"},{"value":"medium","name":"Medium"},{"value":"high","name":"High"}]}]' "$model" "$thought"
        }
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                result='{"protocolVersion":1,"agentCapabilities":{"loadSession":false,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*)
                result='{"sessions":[]}' ;;
            *session/new*)
                result='{"sessionId":"sess-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "model" ]; then model="$val"; fi
                if [ "$cfg" = "thought_level" ]; then thought="$val"; fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"ok"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, endpoints: [.agy: executable])
        defer { engine.shutdown() }

        await engine.start(autoSync: true)

        let catalog = try #require(store.agentCatalogs[.agy])
        #expect(catalog.models.map(\.name) == ["Gemini Neon", "Claude Opus 5.5"])
        #expect(catalog.thoughtLevels.map(\.name) == ["Low", "Medium", "High"])
        #expect(store.current.model == "Gemini Neon")
        #expect(store.current.modelId == "gemini-4-neon")
        #expect(store.current.thoughtLevel == "high")

        // User chooses another model and thinking strength before sending
        let chat = store.current
        chat.modelId = "claude-opus-5-5"
        chat.model = "Claude Opus 5.5"
        chat.thoughtLevel = "medium"
        chat.thoughtLevelName = "Medium"
        chat.draft = "hello"
        engine.send(chat)

        let deadline = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.model == "Claude Opus 5.5")
        #expect(chat.thoughtLevel == "medium")
        #expect(chat.blocks.contains(.prose("ok")))

        let log = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        #expect(log.contains("session/set_config_option"))
        #expect(log.contains("claude-opus-5-5"))
        #expect(log.contains("\"value\":\"medium\""))
    }
}
