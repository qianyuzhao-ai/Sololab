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

        #expect(menu.items.count == 4)
        #expect(menu.items.allSatisfy { !$0.isSectionHeader })
        #expect(menu.items.map(\.title) == ["Antigravity", "Codex", "Grok Build", "Pi"])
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

    @Test func accessModeMenuLocalizesBothCLIModeSetsAndAppliesSelectionViaACP() async throws {
        let agyChat = Conversation("新聊天", .agy, project: nil, modeId: "default")
        let agyCatalog = SessionCatalog(
            modelConfigId: "model",
            currentModelId: nil,
            models: [],
            thoughtConfigId: nil,
            currentThoughtLevel: nil,
            thoughtLevels: [],
            modeConfigId: "mode",
            currentModeId: "default",
            modes: [
                ModeOption(id: "default", name: "Default", description: "Ask before edits and commands, per your permission settings."),
                ModeOption(id: "accept-edits", name: "Accept edits", description: "Approve file edits in the workspace without asking."),
                ModeOption(id: "auto", name: "Auto", description: "Approve edits and safe commands; ask before irreversible actions."),
                ModeOption(id: "plan", name: "Plan", description: "Plan carefully before executing a task."),
                ModeOption(id: "custom-future", name: "Custom Future", description: "Fallback description")
            ]
        )
        let agyTarget = AccessModeActionTarget(chat: agyChat)
        let agyMenu = AccessModePicker.buildMenu(
            chat: agyChat,
            catalog: agyCatalog,
            summaryTitle: "默认权限",
            target: agyTarget
        )
        #expect(agyMenu.items.map(\.title) == ["默认权限", "自动允许编辑", "自动审批", "规划模式", "Custom Future"])
        #expect(agyMenu.items[0].toolTip == "编辑文件与执行命令前按权限设置询问")
        #expect(agyMenu.items[4].toolTip == "Fallback description")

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
        #expect(catalog.modes.map(\.localizedTitle) == ["只读权限", "工作区读写", "自动审查", "完全访问权限"])
        #expect(chat.modeId == "agent-full-access")
        #expect(chat.modeName == "Full access")

        let target = AccessModeActionTarget(chat: chat)
        let menu = AccessModePicker.buildMenu(
            chat: chat,
            catalog: catalog,
            summaryTitle: "完全访问权限",
            target: target
        )
        #expect(menu.items.count == 4)
        #expect(menu.items.allSatisfy { !$0.isSectionHeader })
        #expect(menu.items.allSatisfy { $0.attributedTitle == nil })
        #expect(menu.items.map(\.title) == ["只读权限", "工作区读写", "自动审查", "完全访问权限"])
        #expect(menu.items[1].toolTip == "允许编辑工作区文件；写入工作区外或访问网络前询问")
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

    @Test func antigravityFullAccessSpawnsWithSkipPermissionsFlagAndSwitchesCleanly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        printf 'ARGS:%s\n' "$*" >> invocations
        model="gemini-4-neon"
        mode="default"
        config_json() {
            printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"mode","category":"mode","currentValue":"%s","options":[{"value":"default","name":"Default"},{"value":"accept-edits","name":"Accept edits"},{"value":"auto","name":"Auto"},{"value":"plan","name":"Plan"}]}]' "$model" "$mode"
        }
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*)
                if [ -f has_session ]; then
                    sess_cwd=$(cat has_session)
                    result='{"sessions":[{"sessionId":"sess-agy-1","cwd":"'"$sess_cwd"'","title":"test","updatedAt":"2026-12-22T12:00:00Z"}]}'
                else
                    result='{"sessions":[]}'
                fi ;;
            *session/new*)
                sess_cwd=$(printf '%s' "$line" | sed -E 's/.*"cwd":"([^"]+)".*/\1/')
                printf '%s' "$sess_cwd" > has_session
                result='{"sessionId":"sess-agy-1","configOptions":'"$(config_json)"'}' ;;
            *session/load*)
                for msg in "first turn" "keep full access"; do
                    if grep -Fq "\"text\":\"$msg\"" frames; then
                        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-agy-1","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"'"$msg"'"}}}}'
                        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-agy-1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
                    fi
                done
                result='{"sessionId":"sess-agy-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "mode" ] && [ "$val" = "dangerously-skip-permissions" ]; then
                    echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32602,"message":"Unknown mode"}}'
                    continue
                fi
                if [ "$cfg" = "model" ]; then model="$val"; fi
                if [ "$cfg" = "mode" ]; then mode="$val"; fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-agy-1","update":{"sessionUpdate":"config_option_update","configOptions":'"$(config_json)"'}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-agy-1","update":{"sessionUpdate":"current_mode_update","currentModeId":"'"$mode"'"}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sess-agy-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"ok"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let chat = Conversation("新聊天", .agy, project: nil)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [.agy: executable])
        defer { engine.shutdown() }

        await engine.start(autoSync: false)

        let catalog = try #require(store.agentCatalogs[.agy])
        #expect(catalog.modes.map(\.localizedTitle) == ["默认权限", "自动允许编辑", "自动审批", "规划模式", "完全访问权限"])
        #expect(chat.modeId == "dangerously-skip-permissions")
        let manual = Conversation("新聊天", .agy, modeId: "default")
        manual.applyCatalogDefaults(catalog, onlyIfUnset: false)
        #expect(manual.modeId == "default")
        let other = WorkbenchStore(chats: [Conversation("新聊天", .codex)])
        other.updateCatalog(catalog, for: .agy)
        other.selectAgent(.agy)
        #expect(other.current.modeId == "dangerously-skip-permissions")
        other.newUngroupedChat(agent: .agy)
        #expect(other.current.modeId == "dangerously-skip-permissions")

        let target = AccessModeActionTarget(chat: chat)
        let menu = AccessModePicker.buildMenu(chat: chat, catalog: catalog, summaryTitle: "完全访问权限", target: target)
        #expect(menu.items.count == 5)
        #expect(menu.items[4].title == "完全访问权限")

        // Turn 1 uses the new chat default without a menu click.
        #expect(chat.modeId == "dangerously-skip-permissions")
        chat.draft = "first turn"
        engine.send(chat)
        let deadline1 = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.modeId == "dangerously-skip-permissions")

        #expect(store.agentCatalogs[.agy]?.currentModeId == "default")
        #expect(store.agentCatalogs[.agy]?.modes.last?.id == "dangerously-skip-permissions")

        await engine.sync(chat)
        try #require(chat.syncError == nil)
        #expect(chat.modeId == "dangerously-skip-permissions")
        chat.draft = "keep full access"
        engine.send(chat)
        let deadline = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.modeId == "dangerously-skip-permissions")

        // Turn 3: Switch back to Auto -> should launch `agy acp` without skip flag and set mode=auto
        target.selectMode(menu.items[2])
        #expect(chat.modeId == "auto")
        chat.draft = "second turn"
        engine.send(chat)
        let deadline2 = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.modeId == "auto")

        let invocations = try String(contentsOf: root.appendingPathComponent("invocations"), encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect(invocations == [
            "ARGS:acp", // Catalog probe
            "ARGS:acp --dangerously-skip-permissions", // Reused across Turn 1 & Turn 2 via warm link
            "ARGS:acp", // History sync
            "ARGS:acp" // Auto (respawned when leaving skip-permissions)
        ])

        let frames = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        #expect(!frames.contains("\"value\":\"dangerously-skip-permissions\""))
        #expect(frames.contains("\"value\":\"auto\""))
    }

    @Test func defaultModePreferenceAndTerminalPlanHistoryPreservation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let canonicalPath = root.resolvingSymlinksInPath().path
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        printf 'ARGS:%s\n' "$*" >> invocations
        cd "$(dirname "$0")"
        mode="plan"
        config_json() {
            printf '[{"id":"model","category":"model","currentValue":"gemini-4-neon","options":[{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"mode","category":"mode","currentValue":"%s","options":[{"value":"default","name":"Default"},{"value":"auto","name":"Auto"},{"value":"plan","name":"Plan"}]}]' "$mode"
        }
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}' ;;
            *session/list*)
                result='{"sessions":[{"sessionId":"term-plan-1","cwd":"'"\#(canonicalPath)"'","title":"终端规划会话","updatedAt":"v1"}]}' ;;
            *session/new*)
                mode="default"
                result='{"sessionId":"probe","configOptions":'"$(config_json)"'}' ;;
            *session/load*)
                mode="plan"
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"term-plan-1","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"draft plan"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"term-plan-1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"plan v1"}}}}'
                result='{"sessionId":"term-plan-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                mode="$val"
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                printf '%s\n' "$mode" >> modes_used
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"term-plan-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"plan continued"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let suiteName = "test.defaultMode.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults, avatarStorageDirectory: root)
        settings.setDefaultModeId("auto", for: .agy)

        let dbPath = root.appendingPathComponent("state.db")
        let store = WorkbenchStore.openWorkspace(at: dbPath, legacy: nil)
        store.preferredDefaultModeId = { settings.defaultModeId(for: $0) }
        store.addProject(root)
        let engine = RustCoreEngineClient(store: store, endpoints: [.agy: executable])
        defer { engine.shutdown() }

        await engine.start(autoSync: true)

        // 1. Blank new chat adopts configured default mode ("auto")
        store.newUngroupedChat(agent: .agy)
        #expect(store.current.modeId == "auto")
        #expect(store.current.modeName == "Auto")
        #expect(ModeOption.localizedTitle(id: store.current.modeId ?? "", fallback: store.current.modeName) == "自动审批")

        // 2. Existing terminal session discovered in `plan` mode preserves `plan` (never overwritten by full-access or auto)
        let termChat = try #require(store.chats.first { $0.native?.sessionId == "term-plan-1" })
        await engine.sync(termChat)
        #expect(termChat.modeId == "plan")
        #expect(termChat.modeName == "Plan")
        #expect(ModeOption.localizedTitle(id: termChat.modeId ?? "", fallback: termChat.modeName) == "规划模式")

        // 3. Reopening SQLite preserves `modeId == "plan"`
        store.persist(termChat)
        let reopened = WorkbenchStore.openWorkspace(at: dbPath, legacy: nil)
        let restoredTerm = try #require(reopened.chats.first { $0.native?.sessionId == "term-plan-1" })
        #expect(restoredTerm.modeId == "plan")

        // 4. Continuing the terminal session runs without --dangerously-skip-permissions and stays in `plan` mode
        store.current = termChat
        termChat.draft = "continue planning"
        engine.send(termChat)
        for _ in 0..<250 where termChat.running {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!termChat.running)
        #expect(termChat.modeId == "plan")
        let invocations = try String(contentsOf: root.appendingPathComponent("invocations"), encoding: .utf8)
        #expect(!invocations.contains("--dangerously-skip-permissions"))
        let modesUsed = try String(contentsOf: root.appendingPathComponent("modes_used"), encoding: .utf8)
        #expect(modesUsed.trimmingCharacters(in: .whitespacesAndNewlines) == "plan")
    }
}
