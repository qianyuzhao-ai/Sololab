import AppKit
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
}
