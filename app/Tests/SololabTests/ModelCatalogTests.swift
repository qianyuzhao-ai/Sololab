import SololabCore
import Foundation
import Testing
@testable import Sololab

@MainActor struct ModelCatalogTests {
    @Test(arguments: [true, false])
    func agyRestoredSelectionSurvivesNeonHistoryDefault(acceptsCarbon: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        model=neon
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}' ;;
            *session/load*|*session/set_config_option*)
                case "$line" in
                *session/load*)
                    if [ -f sent ]; then
                        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"saved","update":{"sessionUpdate":"user_message_chunk","content":{"text":"continue"}}}}'
                    fi ;;
                *'"value":"carbon"'*) if \#(acceptsCarbon); then model=carbon; fi ;;
                esac
                result='{"configOptions":[{"id":"model","category":"model","currentValue":"'"$model"'","options":[{"value":"neon","name":"Gemini Neon"},{"value":"carbon","name":"Gemini Carbon"}]}]}' ;;
            *session/prompt*)
                echo "$model" >> sent
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"saved","update":{"sessionUpdate":"config_option_update","configOption":{"id":"model","category":"model","currentValue":"neon"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let db = try WorkspaceDb(path: root.appendingPathComponent("workspace.db").path,
                                 legacyProjects: nil, legacySidebar: nil)
        let original = Conversation("Carbon", .agy, project: nil, model: "Gemini Carbon",
                                    modelId: "carbon", thoughtLevel: "medium")
        original.native = NativeSession(sessionId: "saved", cwd: root.path)
        original.draft = "continue"
        WorkbenchStore(chats: [original], database: db).persist(original)
        let store = WorkbenchStore(chats: [], database: db)
        let chat = store.current
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        await engine.sync(chat)
        #expect(chat.syncError == nil)
        #expect(chat.model == "Gemini Carbon")
        #expect(chat.modelId == "carbon")
        #expect(chat.thoughtLevel == "medium")
        engine.send(chat)
        let deadline = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.modelId == "carbon")
        let sent = root.appendingPathComponent("sent")
        if acceptsCarbon {
            chat.draft = "second turn"
            engine.send(chat)
            let secondDeadline = Date().addingTimeInterval(5)
            while chat.running && Date() < secondDeadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!chat.running)
            #expect(try String(contentsOf: sent, encoding: .utf8) == "carbon\ncarbon\n")
        } else {
            #expect(!FileManager.default.fileExists(atPath: sent.path))
            #expect(chat.draft == "continue")
            #expect(chat.blocks.contains { block in
                if case let .note(text) = block { return text.contains("ACP 未确认") }
                return false
            })
        }
    }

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

        let chat = store.current
        let menu = ModelMenu(chat: chat, catalog: catalog)
        #expect(menu.main.map(\.preview) == ["High", "Medium"])
        let opus = try #require(menu.main.last)
        let medium = try #require(opus.choices.first { $0.title == "Medium" })
        medium.apply(to: chat)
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

        // Live turn catalog updates must never wipe probed per-model efforts or hijack CLI defaults.
        let catalogAfterSend = try #require(store.agentCatalogs[.agy])
        #expect(catalogAfterSend.currentModelId == "gemini-4-neon")
        #expect(catalogAfterSend.models.allSatisfy { $0.effort != nil })
        let menuAfterSend = ModelMenu(chat: chat, catalog: catalogAfterSend)
        #expect(menuAfterSend.main.map { $0.choices.count } == [3, 3])
    }

    @Test func codexAndPiProbeDistinctPerModelEffortsViaACP() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let codexExec = root.appendingPathComponent("codex-acp")
        let codexScript = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        model="gpt-6.3-astra"
        effort="high"
        config_json() {
            if [ "$model" = "gpt-6-luna" ]; then
                printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gpt-6.3-astra","name":"6.3 Astra"},{"value":"gpt-6-luna","name":"6 Luna"}]},{"id":"reasoning_effort","category":"thought_level","currentValue":"%s","options":[{"value":"low","name":"Low"},{"value":"high","name":"High"}]}]' "$model" "$effort"
            else
                printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gpt-6.3-astra","name":"6.3 Astra"},{"value":"gpt-6-luna","name":"6 Luna"}]},{"id":"reasoning_effort","category":"thought_level","currentValue":"%s","options":[{"value":"low","name":"Low"},{"value":"high","name":"High"},{"value":"persistent","name":"Persistent"}]}]' "$model" "$effort"
            fi
        }
        while IFS= read -r line; do
            printf '%s\n' "$line" >> codex_frames
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":false}}' ;;
            *session/new*) result='{"sessionId":"cx-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "model" ]; then model="$val"; fi
                if [ "$cfg" = "reasoning_effort" ]; then
                    if [ "$model" = "gpt-6-luna" ] && [ "$val" = "persistent" ]; then
                        echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32602,"message":"Invalid params"}}'
                        continue
                    fi
                    effort="$val"
                fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"cx-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"ok"}}}}'
                result='{"stopReason":"end_turn"}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try codexScript.write(to: codexExec, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codexExec.path)

        let piExec = root.appendingPathComponent("pi-acp")
        let piScript = #"""
        #!/bin/sh
        model="deepseek/deepseek-v4-pro"
        effort="high"
        config_json() {
            if [ "$model" = "deepseek/deepseek-flash" ]; then
                printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"deepseek/deepseek-flash","name":"DeepSeek Flash"},{"value":"deepseek/deepseek-v4-pro","name":"DeepSeek Pro"}]},{"id":"thought_level","category":"thought_level","currentValue":"%s","options":[{"value":"off","name":"Thinking: off"},{"value":"low","name":"Thinking: low"},{"value":"high","name":"Thinking: high"}]}]' "$model" "$effort"
            else
                printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"deepseek/deepseek-flash","name":"DeepSeek Flash"},{"value":"deepseek/deepseek-v4-pro","name":"DeepSeek Pro"}]},{"id":"thought_level","category":"thought_level","currentValue":"%s","options":[{"value":"off","name":"Thinking: off"},{"value":"high","name":"Thinking: high"}]}]' "$model" "$effort"
            fi
        }
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*) result='{"protocolVersion":1,"agentCapabilities":{"loadSession":false}}' ;;
            *session/new*) result='{"sessionId":"pi-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                if [ "$cfg" = "model" ]; then model="$val"; fi
                if [ "$cfg" = "thought_level" ]; then effort="$val"; fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *) exit 1 ;;
            esac
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":'"$result"'}'
        done
        """#
        try piScript.write(to: piExec, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: piExec.path)

        let store = WorkbenchStore(chats: [Conversation("新聊天", .codex, project: nil)])
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: codexExec, .pi: piExec])
        defer { engine.shutdown() }

        await engine.start(autoSync: false)

        let codexCatalog = try #require(store.agentCatalogs[.codex])
        #expect(codexCatalog.effort(for: "gpt-6.3-astra", agent: .codex).levels.map(\.value) == ["low", "high", "persistent"])
        #expect(codexCatalog.effort(for: "gpt-6-luna", agent: .codex).levels.map(\.value) == ["low", "high"])
        let codexMenu = ModelMenu(chat: store.current, catalog: codexCatalog)
        #expect(codexMenu.main.map { $0.choices.map(\.title) } == [["Low", "High", "Persistent"], ["Low", "High"]])

        // Sending an unsupported effort on 6 Luna must be filtered out instead of failing with -32602.
        let chat = store.current
        chat.modelId = "gpt-6-luna"
        chat.model = "6 Luna"
        chat.thoughtLevel = "persistent"
        chat.draft = "hi"
        engine.send(chat)
        let deadline = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.blocks.contains(.prose("ok")))
        // Probed per-model efforts on Codex must survive after sending a turn on 6 Luna.
        let codexAfter = try #require(store.agentCatalogs[.codex])
        #expect(codexAfter.effort(for: "gpt-6.3-astra", agent: .codex).levels.map(\.value) == ["low", "high", "persistent"])
        #expect(codexAfter.effort(for: "gpt-6-luna", agent: .codex).levels.map(\.value) == ["low", "high"])

        let piCatalog = try #require(store.agentCatalogs[.pi])
        #expect(piCatalog.effort(for: "deepseek/deepseek-flash", agent: .pi).levels.isEmpty)
        #expect(piCatalog.thoughtLevels.map(\.name) == ["off", "high"])
        let flash = try await engine.resolveModel("deepseek/deepseek-flash", for: .pi)
        #expect(flash.effort?.levels.map(\.value) == ["off", "low", "high"])
        #expect(store.agentCatalogs[.pi]?.models.first?.effort == flash.effort)
        #expect(piCatalog.effort(for: "deepseek/deepseek-v4-pro", agent: .pi).levels.map(\.value) == ["off", "high"])
    }

    @Test func codexOverflowSeparatesSelectionFromDefault() throws {
        // <= 6 models stay directly visible without artificial truncation at 4.
        let sixModels = (1...6).map { ModelOption(id: "m\($0)", name: "Model \($0)") }
        let sixCatalog = SessionCatalog(
            modelConfigId: "model", currentModelId: "m1", models: sixModels,
            thoughtConfigId: "reasoning_effort", currentThoughtLevel: "medium",
            thoughtLevels: ["medium", "high"].map { ConfigOptionChoice(value: $0, name: $0) }
        )
        let sixMenu = ModelMenu(chat: Conversation("新聊天", .codex), catalog: sixCatalog)
        #expect(sixMenu.main.count == 6 && sixMenu.more.isEmpty)

        // > 6 models fold secondary models into `more` ("更多模型").
        let models = (1...8).map { ModelOption(id: "m\($0)", name: "Model \($0)") }
        let catalog = SessionCatalog(
            modelConfigId: "model", currentModelId: "m1", models: models,
            thoughtConfigId: "reasoning_effort", currentThoughtLevel: "medium",
            thoughtLevels: ["medium", "high"].map { ConfigOptionChoice(value: $0, name: $0) }
        )
        let chat = Conversation("新聊天", .codex)
        let menu = ModelMenu(chat: chat, catalog: catalog)
        #expect(menu.main.map(\.name) == models.prefix(6).map(\.name))
        #expect(menu.more.map(\.name) == ["Model 7", "Model 8"])
        let high = try #require(menu.more.first?.choices.last)
        high.apply(to: chat)
        let updated = ModelMenu(chat: chat, catalog: catalog)
        #expect(updated.main.first?.choices.first?.isDefault == true)
        #expect(updated.main.allSatisfy { $0.selected == nil })
        #expect(updated.more.first?.selected?.title == "high")
        #expect(chat.modelId == "m7")
        #expect(chat.thoughtLevel == "high")
    }

    @Test func combinedVariantsPreserveModelIDsAndClearSeparateEffort() throws {
        let catalog = SessionCatalog(
            modelConfigId: "model", currentModelId: "a", models: [
                ModelOption(id: "a", name: "Gemini Carbon Low"),
                ModelOption(id: "b", name: "Orchestrator (Gemini 4 Neon)"),
                ModelOption(id: "c", name: "Gemini Carbon Medium"),
                ModelOption(id: "d", name: "Orchestrator (Gemini 4 Carbon)"),
                ModelOption(id: "e", name: "Other")
            ], thoughtConfigId: nil, currentThoughtLevel: nil, thoughtLevels: []
        )
        let chat = Conversation("新聊天", .agy, thoughtLevel: "high")
        let menu = ModelMenu(chat: chat, catalog: catalog)
        #expect(menu.main.map(\.name) == ["Gemini Carbon", "Orchestrator", "Other"])
        #expect(menu.main.map(\.preview) == ["Low", "Gemini 4 Neon", "Other"])
        let medium = try #require(menu.main.first?.choices.last)
        medium.apply(to: chat)
        #expect(chat.modelId == "c")
        #expect(chat.model == "Gemini Carbon Medium")
        #expect(chat.thoughtLevel == nil)
    }

    @Test func mixedModelCatalogGroupsOrchestratorsWithoutEffort() throws {
        let levels = ["low", "medium", "high", "xhigh"].map { ConfigOptionChoice(value: $0, name: $0) }
        let none = ModelEffort(current: nil, levels: [])
        let catalog = SessionCatalog(
            modelConfigId: "model", currentModelId: "neon", models: [
                ModelOption(id: "neon", name: "Gemini Neon", effort: ModelEffort(current: "high", levels: levels)),
                ModelOption(id: "carbon", name: "Gemini Carbon",
                            effort: ModelEffort(current: "medium", levels: Array(levels.prefix(3)))),
                ModelOption(id: "on", name: "Orchestrator (Neon)", effort: none),
                ModelOption(id: "oc", name: "Orchestrator (Carbon)", effort: none)
            ], thoughtConfigId: "thought_level", currentThoughtLevel: "high", thoughtLevels: levels
        )
        let chat = Conversation("新聊天", .agy)
        chat.applyCatalogDefaults(catalog, preferredModelId: "carbon", onlyIfUnset: false)
        #expect(chat.thoughtLevel == "medium")
        let menu = ModelMenu(chat: chat, catalog: catalog)
        #expect(menu.main.map { $0.choices.count } == [4, 3, 2])
        let group = try #require(menu.main.last)
        #expect(group.name == "Orchestrator")
        #expect(group.choices.map(\.title) == ["Gemini 4 Neon", "Gemini 4 Carbon"])
        group.choices.last?.apply(to: chat)
        #expect(chat.modelId == "oc" && chat.thoughtLevel == nil && chat.thoughtLevelName == nil)
        chat.applyCatalogDefaults(catalog, onlyIfUnset: true)
        #expect(chat.thoughtLevel == nil)
        #expect(ModelMenu(chat: chat, catalog: catalog).main.last?.selected?.title == "Gemini 4 Carbon")
    }

    @Test func legacyAntigravityVariantNamesAndRejectedModelFallbackPreserveDraft() async throws {
        let levels = [
            ConfigOptionChoice(value: "low", name: "Low"),
            ConfigOptionChoice(value: "medium", name: "Medium"),
            ConfigOptionChoice(value: "high", name: "High"),
            ConfigOptionChoice(value: "xhigh", name: "Extra")
        ]
        let catalog = SessionCatalog(
            modelConfigId: "model",
            currentModelId: "gemini-4-hydrogen",
            models: [
                ModelOption(
                    id: "gemini-4-hydrogen",
                    name: "Gemini Hydrogen",
                    effort: ModelEffort(current: "medium", levels: Array(levels.prefix(3)))
                ),
                ModelOption(
                    id: "gemini-4-neon",
                    name: "Gemini Neon",
                    effort: ModelEffort(current: "high", levels: levels)
                ),
                ModelOption(
                    id: "gemini-pro-orchestrator-neon",
                    name: "Orchestrator (Neon)",
                    effort: ModelEffort(current: nil, levels: [])
                )
            ],
            thoughtConfigId: "thought_level",
            currentThoughtLevel: "medium",
            thoughtLevels: Array(levels.prefix(3))
        )

        // 1. Legacy combined display name `Gemini Neon (Extra)` with nil modelId resolves to `gemini-4-neon` + `xhigh`
        let resolvedExtra = try #require(catalog.resolveAntigravitySelection(
            modelId: nil,
            modelName: "Gemini Neon (Extra)",
            thoughtLevel: nil
        ))
        #expect(resolvedExtra.modelId == "gemini-4-neon")
        #expect(resolvedExtra.modelName == "Gemini Neon")
        #expect(resolvedExtra.thoughtLevel == "xhigh")
        #expect(resolvedExtra.thoughtLevelName == "Extra")

        // 2. Legacy combined modelId `gemini-4-neon-high` resolves to `gemini-4-neon` + `high`
        let resolvedId = try #require(catalog.resolveAntigravitySelection(
            modelId: "gemini-4-neon-high",
            modelName: "Gemini Neon (High)",
            thoughtLevel: nil
        ))
        #expect(resolvedId.modelId == "gemini-4-neon")
        #expect(resolvedId.thoughtLevel == "high")

        // 3. End-to-end rejected model preserves draft, sets modelFallbackPrompt, and one-click fallback sends on default model
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        model="gemini-4-hydrogen"
        thought="medium"
        config_json() {
            printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gemini-4-hydrogen","name":"Gemini Hydrogen"},{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"thought_level","category":"thought_level","currentValue":"%s","options":[{"value":"low","name":"Low"},{"value":"medium","name":"Medium"},{"value":"high","name":"High"}]}]' "$model" "$thought"
        }
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                result='{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}' ;;
            *session/new*)
                result='{"sessionId":"fb-1","configOptions":'"$(config_json)"'}' ;;
            *session/set_config_option*)
                cfg=$(printf '%s' "$line" | sed -E 's/.*"configId":"([^"]+)".*/\1/')
                val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
                # Simulate restricted model gemini-4-neon refusing to activate
                if [ "$cfg" = "model" ] && [ "$val" != "gemini-4-neon" ]; then model="$val"; fi
                if [ "$cfg" = "thought_level" ]; then thought="$val"; fi
                result='{"configOptions":'"$(config_json)"'}' ;;
            *session/prompt*)
                printf '%s\n' "$model" >> sent_models
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fb-1","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"fallback-ok"}}}}'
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
        await engine.start(autoSync: false)

        let loadedCatalog = try #require(store.agentCatalogs[.agy])
        #expect(loadedCatalog.models.count == 2)

        let chat = store.current
        chat.modelId = "gemini-4-neon"
        chat.model = "Gemini Neon"
        chat.draft = "重要草稿不丢失"
        engine.send(chat)

        let deadline1 = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.draft == "重要草稿不丢失")
        #expect(chat.modelFallbackPrompt != nil)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sent_models").path))

        // One-click fallback switches to CLI default model (Hydrogen) and sends cleanly
        chat.fallbackToCatalogDefaultModel(loadedCatalog)
        #expect(chat.modelFallbackPrompt == nil)
        #expect(chat.modelId == "gemini-4-hydrogen")
        engine.send(chat)
        let deadline2 = Date().addingTimeInterval(5)
        while chat.running && Date() < deadline2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!chat.running)
        #expect(chat.draft.isEmpty)
        #expect(chat.blocks.last == .prose("fallback-ok"))
        #expect(try String(contentsOf: root.appendingPathComponent("sent_models"), encoding: .utf8) == "gemini-4-hydrogen\n")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOLOLAB_TEST_AGY_CATALOG"] == "1"))
    func liveAntigravityCatalog() async throws {
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, endpoints: [.agy: nil])
        defer { engine.shutdown() }
        await engine.start(autoSync: false)
        #expect(store.historyError == nil)
        let catalog = try #require(store.agentCatalogs[.agy])
        let menu = ModelMenu(chat: store.current, catalog: catalog)
        for group in menu.main {
            print(group.name, group.choices.map(\.title))
        }
        #expect(!menu.main.isEmpty)
        #expect(catalog.models.allSatisfy { $0.effort != nil })
    }
}
