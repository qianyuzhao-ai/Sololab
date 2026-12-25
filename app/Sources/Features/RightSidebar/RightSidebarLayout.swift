import Foundation

/// Four-tier pure-docked layout state machine for the left session sidebar, conversation pane,
/// and unified multi-tab right workbench panel (zero floating scrim drawers).
struct RightSidebarLayout: Equatable {
    enum Tier: Equatable, Sendable {
        case fourColumn
        case goldenWorkbench
        case compactSplit
        case maximizedPanel
    }

    var windowWidth: CGFloat = DS.Size.fourColumnMinWidth
    private(set) var wantsLeft = true
    private var openedBelowCollapseWidth = false
    private var manualLeftInWorkbench = false

    var tier: Tier {
        if windowWidth >= DS.Size.fourColumnMinWidth { return .fourColumn }
        if windowWidth >= DS.Size.embeddedTreeAutoCollapseWidth { return .goldenWorkbench }
        if windowWidth >= DS.Size.rightPanelMaximizeThreshold { return .compactSplit }
        return .maximizedPanel
    }

    static func clampedConversationWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return DS.Size.conversationSplitDefaultWidth }
        return min(max(value, DS.Size.conversationSplitMinWidth), DS.Size.conversationSplitMaxWidth)
    }

    static func clampedEmbeddedTreeWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return DS.Size.embeddedTreeWidth }
        return min(max(value, DS.Size.embeddedTreeMinWidth), DS.Size.embeddedTreeMaxWidth)
    }

    func isPanelMaximized(rightPresented: Bool, userMaximized: Bool) -> Bool {
        rightPresented && (userMaximized || tier == .maximizedPanel)
    }

    func leftVisible(rightPresented: Bool, userMaximized: Bool = false) -> Bool {
        if !rightPresented {
            return wantsLeft && (windowWidth >= DS.Size.sidebarAutoCollapseWidth || openedBelowCollapseWidth)
        }
        if isPanelMaximized(rightPresented: true, userMaximized: userMaximized) {
            return false
        }
        switch tier {
        case .fourColumn:
            return wantsLeft
        case .goldenWorkbench:
            return manualLeftInWorkbench
        case .compactSplit, .maximizedPanel:
            return false
        }
    }

    mutating func resize(to width: CGFloat) {
        guard width > 0 else { return }
        if width >= DS.Size.sidebarAutoCollapseWidth { openedBelowCollapseWidth = false }
        if width >= DS.Size.fourColumnMinWidth || width < DS.Size.embeddedTreeAutoCollapseWidth {
            manualLeftInWorkbench = false
        }
        windowWidth = width
    }

    /// Updates left column visibility from a manual user toggle and returns the resulting right panel visibility.
    mutating func setLeft(_ visible: Bool, rightPresented: Bool, userMaximized: Bool = false) -> Bool {
        if !rightPresented {
            wantsLeft = visible
            openedBelowCollapseWidth = visible && windowWidth < DS.Size.sidebarAutoCollapseWidth
            manualLeftInWorkbench = false
            return false
        }
        if isPanelMaximized(rightPresented: true, userMaximized: userMaximized) || tier == .compactSplit {
            wantsLeft = visible
            openedBelowCollapseWidth = visible && windowWidth < DS.Size.sidebarAutoCollapseWidth
            manualLeftInWorkbench = false
            return !visible
        }
        switch tier {
        case .fourColumn:
            wantsLeft = visible
            return true
        case .goldenWorkbench:
            manualLeftInWorkbench = visible
            if visible { wantsLeft = true }
            return true
        case .compactSplit, .maximizedPanel:
            wantsLeft = visible
            return !visible
        }
    }

    mutating func resetWorkbenchOverrides() {
        manualLeftInWorkbench = false
    }

    func leftMaximum(rightPresented: Bool) -> CGFloat {
        guard rightPresented else { return DS.Size.sidebarMaxWidth }
        let reserved = DS.Size.conversationSplitMinWidth + DS.Size.rightPanelMinWidth
        return max(DS.Size.sidebarMinWidth, min(DS.Size.sidebarMaxWidth, windowWidth - reserved))
    }

    func embeddedTreeVisible(preferred: Bool, rightPresented: Bool, userMaximized: Bool, detailWidth: CGFloat) -> Bool {
        guard rightPresented, preferred else { return false }
        let minPanelWithTree = DS.Size.rightPanelMinWidth + DS.Size.embeddedTreeMinWidth + DS.Size.resizeHandleWidth
        if isPanelMaximized(rightPresented: true, userMaximized: userMaximized) {
            return detailWidth >= minPanelWithTree
        }
        if tier == .compactSplit || (tier == .goldenWorkbench && manualLeftInWorkbench) {
            return false
        }
        return detailWidth - DS.Size.conversationSplitMinWidth - DS.Size.resizeHandleWidth >= minPanelWithTree
    }

    func conversationMaxWidth(detailWidth: CGFloat, treeVisible: Bool) -> CGFloat {
        let treeReserve = treeVisible ? (DS.Size.embeddedTreeMinWidth + DS.Size.resizeHandleWidth) : 0
        let available = detailWidth - DS.Size.rightPanelMinWidth - DS.Size.resizeHandleWidth - treeReserve
        return max(DS.Size.conversationSplitMinWidth, min(DS.Size.conversationSplitMaxWidth, available))
    }

    /// Clamps only the rendered conversation width so transient narrow windows never overwrite user preferences.
    func conversationWidth(preferred: CGFloat, detailWidth: CGFloat, treeVisible: Bool) -> CGFloat {
        let clamped = Self.clampedConversationWidth(preferred)
        return min(clamped, conversationMaxWidth(detailWidth: detailWidth, treeVisible: treeVisible))
    }

    func embeddedTreeMaxWidth(panelWidth: CGFloat) -> CGFloat {
        let available = panelWidth - DS.Size.rightPanelMinWidth - DS.Size.resizeHandleWidth
        return max(DS.Size.embeddedTreeMinWidth, min(DS.Size.embeddedTreeMaxWidth, available))
    }

    func embeddedTreeWidth(preferred: CGFloat, panelWidth: CGFloat) -> CGFloat {
        let clamped = Self.clampedEmbeddedTreeWidth(preferred)
        return min(clamped, embeddedTreeMaxWidth(panelWidth: panelWidth))
    }
}
