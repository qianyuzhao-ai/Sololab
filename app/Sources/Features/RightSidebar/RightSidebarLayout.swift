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

    static var minPanelWidthForEmbeddedTree: CGFloat {
        DS.Size.rightPanelMinWidth + DS.Size.embeddedTreeMinWidth + DS.Size.resizeHandleWidth
    }

    static var idealPanelWidthForEmbeddedTree: CGFloat {
        DS.Size.rightPanelMinWidth + DS.Size.embeddedTreeWidth + DS.Size.resizeHandleWidth
    }

    static func clampedConversationWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return DS.Size.conversationSplitDefaultWidth }
        return max(value, DS.Size.conversationSplitMinWidth)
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

    func canPresentEmbeddedTree(rightPresented: Bool, userMaximized: Bool, detailWidth: CGFloat) -> Bool {
        guard rightPresented else { return false }
        if isPanelMaximized(rightPresented: true, userMaximized: userMaximized) {
            return detailWidth >= Self.minPanelWidthForEmbeddedTree
        }
        return detailWidth - DS.Size.conversationSplitMinWidth - DS.Size.resizeHandleWidth >= Self.minPanelWidthForEmbeddedTree
    }

    func embeddedTreeVisible(
        preferred: Bool,
        rightPresented: Bool,
        userMaximized: Bool,
        detailWidth: CGFloat,
        panelWidth: CGFloat? = nil
    ) -> Bool {
        guard rightPresented, preferred else { return false }
        let maximized = isPanelMaximized(rightPresented: true, userMaximized: userMaximized)
        let resolvedPanelWidth: CGFloat = {
            if let panelWidth, panelWidth > 0 { return panelWidth }
            if maximized { return detailWidth }
            let chat = conversationWidth(preferred: DS.Size.conversationSplitDefaultWidth, detailWidth: detailWidth)
            return detailWidth - chat - DS.Size.resizeHandleWidth
        }()
        if !maximized {
            if tier == .goldenWorkbench && manualLeftInWorkbench && panelWidth == nil {
                return false
            }
            let requiredWidth = tier == .compactSplit
                ? Self.idealPanelWidthForEmbeddedTree
                : Self.minPanelWidthForEmbeddedTree
            return resolvedPanelWidth >= requiredWidth
        }
        return resolvedPanelWidth >= Self.minPanelWidthForEmbeddedTree
    }

    func conversationMaxWidth(detailWidth: CGFloat) -> CGFloat {
        let available = detailWidth - DS.Size.rightPanelMinWidth - DS.Size.resizeHandleWidth
        return max(DS.Size.conversationSplitMinWidth, available)
    }

    /// Clamps only the rendered conversation width so transient narrow windows never overwrite user preferences.
    func conversationWidth(preferred: CGFloat, detailWidth: CGFloat) -> CGFloat {
        let clamped = Self.clampedConversationWidth(preferred)
        return min(clamped, conversationMaxWidth(detailWidth: detailWidth))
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
