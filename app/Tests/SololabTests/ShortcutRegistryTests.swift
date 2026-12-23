import Carbon.HIToolbox
import Foundation
import Testing
@testable import Sololab

@MainActor
struct ShortcutRegistryTests {
    @Test func defaultsPersistValidateAndResetCleanly() throws {
        let suite = "dev.sololab.tests.shortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = ShortcutRegistry(defaults: defaults)
        #expect(registry.binding(for: .toggleVoiceInput).displayString == "⌥D")
        #expect(registry.binding(for: .newUngroupedChat).displayString == "⌘N")
        #expect(registry.binding(for: .toggleSidebar).displayString == "⌃⌘S")
        #expect(registry.binding(for: .toggleSessionSummary).displayString == "⌥I")
        #expect(registry.binding(for: .openDesignLab).displayString == "⇧⌘D")
        #expect(registry.hasAnyCustomBinding == false)

        // Bare key or Shift-only key must be rejected.
        let bareD = ShortcutBinding(key: "d", keyCode: UInt16(kVK_ANSI_D), modifiers: [])
        let shiftD = ShortcutBinding(key: "d", keyCode: UInt16(kVK_ANSI_D), modifiers: [.shift])
        #expect(registry.validate(bareD, for: .toggleVoiceInput) == .missingPrimaryModifier)
        #expect(registry.validate(shiftD, for: .toggleVoiceInput) == .missingPrimaryModifier)
        if case .failure(.missingPrimaryModifier) = registry.setBinding(bareD, for: .toggleVoiceInput) {} else {
            Issue.record("Expected bare key to fail with missingPrimaryModifier")
        }

        // System reserved shortcuts must be rejected.
        let cmdQ = ShortcutBinding(key: "q", keyCode: UInt16(kVK_ANSI_Q), modifiers: [.command])
        let cmdComma = ShortcutBinding(key: ",", keyCode: UInt16(kVK_ANSI_Comma), modifiers: [.command])
        if case .failure(.systemReserved) = registry.setBinding(cmdQ, for: .toggleVoiceInput) {} else {
            Issue.record("Expected ⌘Q to be rejected as system reserved")
        }
        if case .failure(.systemReserved) = registry.setBinding(cmdComma, for: .toggleVoiceInput) {} else {
            Issue.record("Expected ⌘, to be rejected as system reserved")
        }

        // Cross-action conflict must be detected.
        let cmdN = ShortcutBinding(key: "n", keyCode: UInt16(kVK_ANSI_N), modifiers: [.command])
        #expect(registry.validate(cmdN, for: .toggleVoiceInput) == .conflictsWithAction(.newUngroupedChat))
        if case .failure(.conflictsWithAction(.newUngroupedChat)) = registry.setBinding(cmdN, for: .toggleVoiceInput) {} else {
            Issue.record("Expected ⌘N to conflict with newUngroupedChat")
        }

        // Valid custom binding persists across instances.
        let optSpace = ShortcutBinding(key: " ", keyCode: UInt16(kVK_Space), modifiers: [.option])
        try registry.setBinding(optSpace, for: .toggleVoiceInput).get()
        #expect(registry.isCustom(.toggleVoiceInput) == true)
        #expect(registry.binding(for: .toggleVoiceInput).displayString == "⌥Space")

        let reloaded = ShortcutRegistry(defaults: defaults)
        #expect(reloaded.binding(for: .toggleVoiceInput) == optSpace)
        #expect(reloaded.hasAnyCustomBinding == true)

        reloaded.reset(.toggleVoiceInput)
        #expect(reloaded.binding(for: .toggleVoiceInput).displayString == "⌥D")
        #expect(reloaded.hasAnyCustomBinding == false)
    }
}
