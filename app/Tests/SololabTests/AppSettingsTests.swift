import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor
struct AppSettingsTests {
    @Test func settingsPersistAcrossInstancesAndResetCustomExecutable() {
        let suite = "dev.sololab.tests.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearance == .system)
        #expect(settings.defaultAgent == .agy)
        #expect(settings.autoFollowOutput == true)
        #expect(settings.sendShortcut == .returnKey)
        #expect(settings.autoRefreshHistory == true)
        #expect(settings.customExecutablePath(for: .agy) == nil)
        #expect(settings.defaultModelId(for: .codex) == nil)

        settings.appearance = .dark
        settings.defaultAgent = .codex
        settings.autoFollowOutput = false
        settings.sendShortcut = .commandReturn
        settings.autoRefreshHistory = false
        settings.setCustomExecutablePath("/usr/bin/env", for: .agy)
        settings.setDefaultModelId("gpt-6.2-sol", for: .codex)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.colorScheme == .dark)
        #expect(reloaded.defaultAgent == .codex)
        #expect(reloaded.autoFollowOutput == false)
        #expect(reloaded.sendShortcut == .commandReturn)
        #expect(reloaded.autoRefreshHistory == false)
        #expect(reloaded.customExecutablePath(for: .agy) == "/usr/bin/env")
        #expect(reloaded.executableURL(for: .agy)?.path == "/usr/bin/env")
        #expect(reloaded.defaultModelId(for: .codex) == "gpt-6.2-sol")

        let probe = reloaded.locateExecutable(for: .agy)
        #expect(probe.isCustom == true)
        #expect(probe.exists == true)

        reloaded.setCustomExecutablePath(nil, for: .agy)
        reloaded.setDefaultModelId(nil, for: .codex)
        #expect(reloaded.customExecutablePath(for: .agy) == nil)
        #expect(reloaded.executableURL(for: .agy) == nil)
        #expect(reloaded.defaultModelId(for: .codex) == nil)
    }

    @Test func storeAppliesPreferredDefaultAgentAndPerCLIDefaultModelToNewChats() {
        let suite = "dev.sololab.tests.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.defaultAgent = .codex
        settings.setDefaultModelId("gpt-6.2-sol", for: .codex)

        let store = WorkbenchStore(chats: [])
        store.preferredDefaultAgent = { settings.defaultAgent }
        store.preferredDefaultModelId = { settings.defaultModelId(for: $0) }
        store.updateCatalog(
            SessionCatalog(
                modelConfigId: "model",
                currentModelId: "gpt-6.3-astra",
                models: [
                    ModelOption(id: "gpt-6.3-astra", name: "6.3 Astra"),
                    ModelOption(id: "gpt-6.2-sol", name: "6.2 Sol")
                ],
                thoughtConfigId: "reasoning_effort",
                currentThoughtLevel: "medium",
                thoughtLevels: [
                    ConfigOptionChoice(value: "low", name: "Low"),
                    ConfigOptionChoice(value: "medium", name: "Medium"),
                    ConfigOptionChoice(value: "high", name: "High")
                ]
            ),
            for: .codex
        )

        store.newUngroupedChat()
        #expect(store.current.agent == .codex)
        #expect(store.current.modelId == "gpt-6.2-sol")
        #expect(store.current.model == "6.2 Sol")
        #expect(store.current.thoughtLevel == "medium")
    }
}
