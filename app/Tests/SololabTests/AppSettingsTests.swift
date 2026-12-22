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
        #expect(settings.defaultThoughtLevel(for: .codex) == nil)

        settings.appearance = .dark
        settings.defaultAgent = .codex
        settings.autoFollowOutput = false
        settings.sendShortcut = .commandReturn
        settings.autoRefreshHistory = false
        settings.setCustomExecutablePath("/usr/bin/env", for: .agy)
        settings.setDefaultModelId("gpt-6.2-sol", for: .codex)
        settings.setDefaultThoughtLevel("high", for: .codex)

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
        #expect(reloaded.defaultThoughtLevel(for: .codex) == "high")

        let probe = reloaded.locateExecutable(for: .agy)
        #expect(probe.isCustom == true)
        #expect(probe.exists == true)

        reloaded.setCustomExecutablePath(nil, for: .agy)
        reloaded.setDefaultModelId(nil, for: .codex)
        reloaded.setDefaultThoughtLevel(nil, for: .codex)
        #expect(reloaded.customExecutablePath(for: .agy) == nil)
        #expect(reloaded.executableURL(for: .agy) == nil)
        #expect(reloaded.defaultModelId(for: .codex) == nil)
        #expect(reloaded.defaultThoughtLevel(for: .codex) == nil)
    }

    @Test func storeAppliesPreferredDefaultAgentAndPerCLIDefaultModelToNewChats() {
        let suite = "dev.sololab.tests.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.defaultAgent = .codex
        settings.setDefaultModelId("gpt-6.2-sol", for: .codex)
        settings.setDefaultThoughtLevel("high", for: .codex)

        let store = WorkbenchStore(chats: [])
        store.preferredDefaultAgent = { settings.defaultAgent }
        store.preferredDefaultModelId = { settings.defaultModelId(for: $0) }
        store.preferredDefaultThoughtLevel = { settings.defaultThoughtLevel(for: $0) }
        let fullLevels = [
            ConfigOptionChoice(value: "low", name: "Low"),
            ConfigOptionChoice(value: "medium", name: "Medium"),
            ConfigOptionChoice(value: "high", name: "High"),
            ConfigOptionChoice(value: "persistent", name: "Persistent")
        ]
        let lunaLevels = Array(fullLevels.prefix(3))
        store.updateCatalog(
            SessionCatalog(
                modelConfigId: "model",
                currentModelId: "gpt-6.3-astra",
                models: [
                    ModelOption(
                        id: "gpt-6.3-astra",
                        name: "6.3 Astra",
                        effort: ModelEffort(current: "medium", levels: fullLevels)
                    ),
                    ModelOption(
                        id: "gpt-6.2-sol",
                        name: "6.2 Sol",
                        effort: ModelEffort(current: "medium", levels: lunaLevels)
                    )
                ],
                thoughtConfigId: "reasoning_effort",
                currentThoughtLevel: "medium",
                thoughtLevels: fullLevels
            ),
            for: .codex
        )

        store.newUngroupedChat()
        #expect(store.current.agent == .codex)
        #expect(store.current.modelId == "gpt-6.2-sol")
        #expect(store.current.model == "6.2 Sol")
        #expect(store.current.thoughtLevel == "high")
        #expect(store.current.thoughtLevelName == "High")

        // Unsupported preferred thought level falls back to the selected model's default.
        settings.setDefaultThoughtLevel("persistent", for: .codex)
        store.applyPreferredDefaultModel(for: .codex)
        #expect(store.current.thoughtLevel == "medium")
        #expect(store.current.thoughtLevelName == "Medium")
    }

    @Test func userAvatarAndMessageColorPreferencesPersistAndImportCleanly() throws {
        let suite = "dev.sololab.tests.avatar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let settings = AppSettings(defaults: defaults, avatarStorageDirectory: tempDir)
        #expect(settings.userAvatarPreset == .person)
        #expect(settings.hasCustomAvatar == false)
        #expect(settings.userMessageColorMode == .system)

        settings.userMessageColorMode = .custom
        settings.userMessageCustomHex = "#5E5CE6"

        let samplePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let sourceFile = tempDir.appendingPathComponent("input.png")
        try samplePNG.write(to: sourceFile)
        #expect(settings.importCustomAvatar(from: sourceFile) == true)
        #expect(settings.userAvatarPreset == .customImage)
        #expect(settings.hasCustomAvatar == true)
        #expect(settings.cachedCustomAvatarImage != nil)

        let reloaded = AppSettings(defaults: defaults, avatarStorageDirectory: tempDir)
        #expect(reloaded.userAvatarPreset == .customImage)
        #expect(reloaded.hasCustomAvatar == true)
        #expect(reloaded.cachedCustomAvatarImage != nil)
        #expect(reloaded.userMessageColorMode == .custom)
        #expect(reloaded.userMessageCustomHex == "#5E5CE6")

        reloaded.resetCustomAvatar()
        #expect(reloaded.userAvatarPreset == .person)
        #expect(reloaded.hasCustomAvatar == false)
        #expect(reloaded.cachedCustomAvatarImage == nil)
    }
}
