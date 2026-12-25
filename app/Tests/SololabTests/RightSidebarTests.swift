import Foundation
import SololabCore
import Testing
@testable import Sololab

struct RightSidebarTests {
    @MainActor @Test func settingsAndShortcutSurviveRelaunch() throws {
        let name = "rightSidebar.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.isRightSidebarPresented)
        #expect(settings.rightSidebarTab == .changes)
        #expect(settings.rightSidebarWidth == 280)
        #expect(!settings.showHiddenWorkspaceFiles)
        #expect(settings.shortcuts.binding(for: .toggleRightSidebar).displayString == "⌥⌘I")
        #expect(settings.shortcuts.validate(ShortcutAction.toggleSessionSummary.defaultBinding, for: .toggleRightSidebar)
            == .conflictsWithAction(.toggleSessionSummary))
        let custom = ShortcutBinding(key: "i", keyCode: 34, modifiers: [.command, .shift])
        try settings.shortcuts.setBinding(custom, for: .toggleRightSidebar).get()
        settings.isRightSidebarPresented = true
        settings.rightSidebarTab = .outline
        settings.showHiddenWorkspaceFiles = true
        settings.rightSidebarWidth = -100
        #expect(settings.rightSidebarWidth == 240)
        settings.rightSidebarWidth = 900
        #expect(settings.rightSidebarWidth == 420)
        settings.rightSidebarWidth = 314
        let loaded = AppSettings(defaults: defaults)
        #expect(loaded.isRightSidebarPresented)
        #expect(loaded.rightSidebarWidth == 314)
        #expect(loaded.rightSidebarTab == .outline)
        #expect(loaded.showHiddenWorkspaceFiles)
        #expect(loaded.shortcuts.binding(for: .toggleRightSidebar) == custom)
    }

    @Test func automaticCollapseRespectsManualIntent() {
        var layout = RightSidebarLayout()
        layout.resize(to: 1040)
        #expect(layout.mode == .columns)
        #expect(layout.leftVisible(rightPresented: true))
        #expect(layout.panelWidth(preferred: 420, detailWidth: 800) == 280)
        layout.resize(to: 1039)
        #expect(layout.mode == .exclusive)
        #expect(!layout.leftVisible(rightPresented: true))
        #expect(layout.leftVisible(rightPresented: false))
        layout.resize(to: 760)
        #expect(layout.mode == .exclusive)
        #expect(layout.panelWidth(preferred: 420, detailWidth: 760) == 240)
        let exclusiveRight = layout.setLeft(true, rightPresented: true)
        #expect(!exclusiveRight)
        layout.resize(to: 759)
        #expect(layout.mode == .drawer)
        #expect(!layout.leftVisible(rightPresented: true))
        layout.resize(to: 480)
        #expect(!layout.leftVisible(rightPresented: false))
        #expect(layout.panelWidth(preferred: 420, detailWidth: 480) == 416)
        layout.resize(to: 1240)
        #expect(layout.leftVisible(rightPresented: true))
        let manualRight = layout.setLeft(false, rightPresented: true)
        #expect(manualRight)
        layout.resize(to: 730)
        layout.resize(to: 1080)
        #expect(!layout.leftVisible(rightPresented: true))
        let wideRight = layout.setLeft(true, rightPresented: true)
        #expect(wideRight)
    }
}
