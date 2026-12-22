import AppKit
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
}
