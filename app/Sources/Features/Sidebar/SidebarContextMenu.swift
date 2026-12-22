import AppKit
import SwiftUI

extension ProjectFolderTint {
    var swiftUIColor: Color {
        switch self {
        case .gray: DS.Color.folderGray
        case .green: DS.Color.folderGreen
        case .blue: DS.Color.folderBlue
        case .purple: DS.Color.folderPurple
        case .yellow: DS.Color.folderYellow
        case .pink: DS.Color.folderPink
        case .red: DS.Color.folderRed
        case .orange: DS.Color.folderOrange
        }
    }

    var backgroundWash: Color {
        switch self {
        case .gray: DS.Color.folderBgGray
        case .green: DS.Color.folderBgGreen
        case .blue: DS.Color.folderBgBlue
        case .purple: DS.Color.folderBgPurple
        case .yellow: DS.Color.folderBgYellow
        case .pink: DS.Color.folderBgPink
        case .red: DS.Color.folderBgRed
        case .orange: DS.Color.folderBgOrange
        }
    }
}

// MARK: - Folder Right-Click Menu Card

struct FolderContextMenuCard: View {
    let projectName: String
    @Bindable var store: WorkbenchStore
    var onDismiss: () -> Void

    private var project: WorkspaceProject {
        store.allWorkspaceProjects.first { $0.name == projectName } ?? WorkspaceProject(name: projectName)
    }

    private var canReveal: Bool {
        store.canRevealInFinder(project)
    }

    private var hasChats: Bool {
        store.allSessionsCount(in: project.name) > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            swatchPickerRow

            menuDivider

            ContextMenuActionRow(
                icon: project.isPinned ? "pin.slash" : "pin",
                title: project.isPinned ? "取消置顶" : "置顶"
            ) {
                let target = project.name
                onDismiss()
                store.toggleProjectPin(target)
            }

            ContextMenuActionRow(
                icon: "character.cursor.ibeam",
                title: "重命名"
            ) {
                let target = project.name
                onDismiss()
                store.beginRenamingProject(target)
            }

            ContextMenuActionRow(
                icon: "folder",
                title: "在 Finder 中显示",
                enabled: canReveal
            ) {
                let target = project
                onDismiss()
                store.revealInFinder(target)
            }

            ContextMenuActionRow(
                icon: "archivebox",
                title: "归档项目下的所有聊天",
                enabled: hasChats
            ) {
                let target = project.name
                onDismiss()
                store.archiveAllChats(in: target)
            }

            menuDivider

            ContextMenuActionRow(
                icon: "xmark",
                title: "移除项目"
            ) {
                let target = project.name
                onDismiss()
                store.removeProject(target)
            }
        }
        .padding(.vertical, DS.Space.md)
        .padding(.horizontal, DS.Space.md)
        .frame(width: DS.Size.menuWidth)
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
        .dsShadow(DS.Shadow.floating)
    }

    private var swatchPickerRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(ProjectFolderTint.allCases.enumerated()), id: \.element.id) { index, tint in
                if index > 0 {
                    Spacer(minLength: 0)
                }
                let isSelected = project.folderTint == tint
                Button {
                    store.setProjectTint(project.name, tint: tint)
                } label: {
                    ZStack {
                        if isSelected {
                            Circle()
                                .strokeBorder(DS.Color.contentPrimary, lineWidth: 1.5)
                                .frame(width: DS.Size.swatchRing, height: DS.Size.swatchRing)
                        }
                        Circle()
                            .fill(tint.swiftUIColor)
                            .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
                    }
                    .frame(width: DS.Size.swatchRing, height: DS.Size.swatchRing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tint.rawValue)
                .accessibilityLabel("文件夹颜色：\(tint.rawValue)")
            }
        }
        .padding(.horizontal, DS.Space.xs)
        .padding(.vertical, DS.Space.xs)
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, DS.Space.xxs)
    }
}

// MARK: - Chat Right-Click Menu Card

struct ChatContextMenuCard: View {
    let chat: Conversation
    @Bindable var store: WorkbenchStore
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ContextMenuActionRow(
                icon: chat.isPinned ? "pin.slash" : "pin",
                title: chat.isPinned ? "取消置顶" : "置顶"
            ) {
                onDismiss()
                store.togglePin(chat)
            }

            ContextMenuActionRow(
                icon: "character.cursor.ibeam",
                title: "重命名"
            ) {
                onDismiss()
                store.beginRenamingChat(chat)
            }

            ContextMenuActionRow(
                icon: "doc.on.doc",
                title: "复制标题"
            ) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(chat.title, forType: .string)
                onDismiss()
            }

            ContextMenuActionRow(
                icon: "archivebox",
                title: "归档聊天"
            ) {
                onDismiss()
                store.archiveChat(chat)
            }

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .padding(.horizontal, DS.Space.xs)
                .padding(.vertical, DS.Space.xxs)

            ContextMenuActionRow(
                icon: "trash",
                title: "删除聊天",
                destructive: true
            ) {
                onDismiss()
                store.archiveChat(chat)
            }
        }
        .padding(.vertical, DS.Space.md)
        .padding(.horizontal, DS.Space.md)
        .frame(width: DS.Size.menuWidth)
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
        .dsShadow(DS.Shadow.floating)
    }
}

private struct ContextMenuActionRow: View {
    let icon: String
    let title: String
    var enabled = true
    var destructive = false
    let action: () -> Void
    @State private var hovered = false

    private var foreground: Color {
        guard enabled else { return DS.Color.contentTertiary }
        if destructive { return DS.Color.statusDanger }
        return DS.Color.contentPrimary
    }

    private var iconForeground: Color {
        guard enabled else { return DS.Color.contentTertiary }
        if destructive { return DS.Color.statusDanger }
        return DS.Color.contentSecondary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: icon)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(iconForeground)
                    .frame(width: DS.Size.iconLg)
                Text(title)
                    .font(DS.Typography.control)
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlMd)
            .background(
                hovered && enabled ? DS.Color.surfaceHover : Color.clear,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovered = $0 }
    }
}

// MARK: - AppKit Floating Context Panel Presenter

@MainActor
final class FloatingContextMenuPresenter {
    static let shared = FloatingContextMenuPresenter()

    private var panel: NSPanel?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var keyMonitor: Any?

    func present<Content: View>(
        at screenPoint: NSPoint,
        parentWindow: NSWindow?,
        colorScheme: ColorScheme,
        @ViewBuilder content: (@escaping () -> Void) -> Content
    ) {
        dismiss()

        let dismissAction: () -> Void = { [weak self] in
            self?.dismiss()
        }

        let shadowOutset = DS.Space.xxl
        let rootView = content(dismissAction)
            .padding(shadowOutset)
            .environment(\.colorScheme, colorScheme)

        let hosting = NSHostingView(rootView: rootView)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)

        var originX = screenPoint.x - shadowOutset + DS.Space.xs
        var originY = screenPoint.y - size.height + shadowOutset - DS.Space.xs

        if let screen = parentWindow?.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            originX = min(max(visible.minX, originX), visible.maxX - size.width)
            originY = max(visible.minY, min(originY, visible.maxY - size.height))
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.level = .popUpMenu
        newPanel.appearance = parentWindow?.effectiveAppearance
        newPanel.contentView = hosting
        newPanel.orderFront(nil)
        self.panel = newPanel

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.window != panel {
                self.dismiss()
            }
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    func dismiss() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Non-Intrusive Right-Click Background Anchor

private struct RightClickDetectorView: NSViewRepresentable {
    let onRightClick: (NSPoint, NSWindow?) -> Void

    final class HostNSView: NSView {
        var onRightClick: ((NSPoint, NSWindow?) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
                    guard let self, let win = self.window, event.window == win else { return event }
                    let isSecondary = event.type == .rightMouseDown
                        || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
                    guard isSecondary else { return event }

                    let localPoint = self.convert(event.locationInWindow, from: nil)
                    guard self.bounds.contains(localPoint), !self.isHiddenOrHasHiddenAncestor else {
                        return event
                    }
                    let screenPoint = win.convertPoint(toScreen: event.locationInWindow)
                    self.onRightClick?(screenPoint, win)
                    return nil
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        isolated deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }

    func makeNSView(context: Context) -> HostNSView {
        let view = HostNSView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: HostNSView, context: Context) {
        nsView.onRightClick = onRightClick
    }
}

extension View {
    func onSecondaryClick(perform action: @escaping (NSPoint, NSWindow?) -> Void) -> some View {
        background(RightClickDetectorView(onRightClick: action))
    }
}
