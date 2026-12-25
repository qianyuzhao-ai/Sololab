import Foundation

enum RightSidebarTab: String, CaseIterable, Sendable {
    case changes, files, outline

    var title: String {
        switch self {
        case .changes: "变更"
        case .files: "文件"
        case .outline: "大纲"
        }
    }
}

/// The native left column has a user preference independent of temporary geometry constraints.
struct RightSidebarLayout: Equatable {
    enum Mode { case columns, exclusive, drawer }

    var windowWidth: CGFloat = DS.Size.dualSidebarMinWidth
    private(set) var wantsLeft = true
    private var openedBelowCollapseWidth = false

    var mode: Mode {
        if windowWidth < DS.Size.rightSidebarOverlayThreshold { return .drawer }
        return windowWidth < DS.Size.dualSidebarMinWidth ? .exclusive : .columns
    }

    static func clampedWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return DS.Size.rightSidebarWidth }
        return min(max(value, DS.Size.rightSidebarMinWidth), DS.Size.rightSidebarMaxWidth)
    }

    func leftVisible(rightPresented: Bool) -> Bool {
        if rightPresented && mode != .columns { return false }
        return wantsLeft && (windowWidth >= DS.Size.sidebarAutoCollapseWidth || openedBelowCollapseWidth)
    }

    mutating func resize(to width: CGFloat) {
        guard width > 0 else { return }
        if width >= DS.Size.sidebarAutoCollapseWidth { openedBelowCollapseWidth = false }
        windowWidth = width
    }

    /// Returns the new right column visibility for a manual left column toggle.
    mutating func setLeft(_ visible: Bool, rightPresented: Bool) -> Bool {
        wantsLeft = visible
        openedBelowCollapseWidth = visible && windowWidth < DS.Size.sidebarAutoCollapseWidth
        return rightPresented && (!visible || mode == .columns)
    }

    func leftMaximum(rightPresented: Bool) -> CGFloat {
        guard rightPresented && mode == .columns else { return DS.Size.sidebarMaxWidth }
        return min(DS.Size.sidebarMaxWidth, windowWidth - DS.Size.inspectorReadingMinWidth - DS.Size.rightSidebarMinWidth)
    }

    /// Clamp only the rendered width. A transient narrow window must not overwrite the saved width.
    func panelWidth(preferred: CGFloat, detailWidth: CGFloat) -> CGFloat {
        let width = Self.clampedWidth(preferred)
        if mode == .drawer {
            return min(width, max(0, detailWidth - DS.Size.rightSidebarOverlayInset))
        }
        let reserved = mode == .columns ? DS.Size.inspectorReadingMinWidth : DS.Size.compactReadingThreshold
        return min(width, max(DS.Size.rightSidebarMinWidth, detailWidth - reserved))
    }
}
