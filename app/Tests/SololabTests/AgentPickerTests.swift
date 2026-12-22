import AppKit
import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor
struct AgentPickerTests {
    @Test func menuShowsOnlyIntegratedCLIsWithVisibleLogosAndCleanTitles() {
        var selected: Agent?
        let target = AgentMenuActionTarget { selected = $0 }
        let menu = AgentPicker.buildMenu(currentAgent: .codex, target: target)

        #expect(menu.items.count == 2)
        #expect(menu.items.allSatisfy { !$0.isSectionHeader })
        #expect(menu.items.map(\.title) == ["Antigravity", "Codex"])
        #expect(menu.items.allSatisfy { $0.attributedTitle == nil })
        #expect(menu.items.allSatisfy { $0.image != nil })
        #expect(menu.items.allSatisfy { $0.preferredImageVisibility == .visible })
        #expect(menu.items[0].state == .off)
        #expect(menu.items[1].state == .on)

        target.selectItem(menu.items[0])
        #expect(selected == .agy)
    }

    @Test func modelEffortMenuHasNoTopSectionHeader() {
        let chat = Conversation("新聊天", .agy, model: "Gemini Neon", modelId: "gemini-neon")
        let catalog = SessionCatalog(
            modelConfigId: "model",
            currentModelId: "gemini-neon",
            models: [
                ModelOption(id: "gemini-neon", name: "Gemini Neon"),
                ModelOption(id: "gemini-carbon", name: "Gemini Carbon")
            ],
            thoughtConfigId: "thought_level",
            currentThoughtLevel: "high",
            thoughtLevels: [
                ConfigOptionChoice(value: "medium", name: "Medium"),
                ConfigOptionChoice(value: "high", name: "High")
            ]
        )
        let target = ModelConfigActionTarget(chat: chat)
        let menu = ModelEffortPicker.buildMenu(
            chat: chat,
            catalog: catalog,
            summaryTitle: "Gemini Neon High",
            target: target
        )

        #expect(menu.items.count == 2)
        #expect(menu.items.allSatisfy { !$0.isSectionHeader })
        #expect(menu.items[0].title == "Gemini Neon  High")
        #expect(menu.items[1].title == "Gemini Carbon")
    }

    @Test func accessModeMenuShowsRawEnglishACPNamesWithTooltipsAndAppliesSelectionViaACP() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("codex-acp")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        model="gpt-6.3-astra"
        mode="agent-full-access"
        config_json() {
            printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gpt-6.3-astra","name":"6.3 Astra"}]},{"id":"mode","category":"mode","currentValue":"%s","options":[{"value":"read-only","name":"Read-only","description":"Requires approval to edit files and access the internet."},{"value":"workspace-write","name":"Workspace access","description":"Edit workspace files; ask before writing outside the workspace."},{"value":"agent","name":"Auto review","description":"Only ask for actions detected as potentially unsafe"},{"value":"agent-full-access","name":"Full access","description":"Unrestricted access to the internet and any file on your computer"}]}]' "$model" "$mode"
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
                result='{"sessionId":"sess-codex-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "model" ]; then model="$val"; fi
                if [ "$cfg" = "mode" ]; then mode="$val"; fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-codex-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"done"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let chat = Conversation("新聊天", .codex, project: nil)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }

        await engine.start(autoSync: false)

        let catalog = try #require(store.agentCatalogs[.codex])
        #expect(catalog.modes.map(\.name) == ["Read-only", "Workspace access", "Auto review", "Full access"])
        #expect(chat.modeId == "agent-full-access")
        #expect(chat.modeName == "Full access")

        let target = AccessModeActionTarget(chat: chat)
        let menu = AccessModePicker.buildMenu(
            chat: chat,
            catalog: catalog,
            summaryTitle: chat.modeName ?? "Default",
            target: target
        )
        #expect(menu.items.count == 4)
        #expect(menu.items.allSatisfy { !$0.isSectionHeader })
        #expect(menu.items.allSatisfy { $0.attributedTitle == nil })
        #expect(menu.items.map(\.title) == ["Read-only", "Workspace access", "Auto review", "Full access"])
        #expect(menu.items[1].toolTip == "Edit workspace files; ask before writing outside the workspace.")
        #expect(menu.items[3].state == .on)

        target.selectMode(menu.items[1])
        #expect(chat.modeId == "workspace-write")
        #expect(chat.modeName == "Workspace access")

        chat.draft = "check permissions"
        engine.send(chat)

        let deadline = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.modeId == "workspace-write")
        #expect(chat.modeName == "Workspace access")
        #expect(chat.blocks.contains(.prose("done")))

        let log = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        #expect(log.contains("\"configId\":\"mode\""))
        #expect(log.contains("\"value\":\"workspace-write\""))
    }
}
