import Foundation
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
        #expect(settings.autoFollowOutput == true)
        #expect(settings.sendShortcut == .returnKey)
        #expect(settings.autoRefreshHistory == true)
        #expect(settings.customExecutablePath(for: .agy) == nil)

        settings.appearance = .dark
        settings.autoFollowOutput = false
        settings.sendShortcut = .commandReturn
        settings.autoRefreshHistory = false
        settings.setCustomExecutablePath("/usr/bin/env", for: .agy)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.colorScheme == .dark)
        #expect(reloaded.autoFollowOutput == false)
        #expect(reloaded.sendShortcut == .commandReturn)
        #expect(reloaded.autoRefreshHistory == false)
        #expect(reloaded.customExecutablePath(for: .agy) == "/usr/bin/env")
        #expect(reloaded.executableURL(for: .agy)?.path == "/usr/bin/env")

        let probe = reloaded.locateExecutable(for: .agy)
        #expect(probe.isCustom == true)
        #expect(probe.exists == true)

        reloaded.setCustomExecutablePath(nil, for: .agy)
        #expect(reloaded.customExecutablePath(for: .agy) == nil)
        #expect(reloaded.executableURL(for: .agy) == nil)
    }
}
