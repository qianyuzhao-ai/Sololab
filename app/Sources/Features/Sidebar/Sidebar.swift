import AppKit
import SwiftUI

@MainActor private func chooseProjectDirectory() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = "选择目录"
    return panel.runModal() == .OK ? panel.url : nil
}

struct Sidebar: View {
    @Environment(\.colorScheme) private var currentAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var onOpenDesignLab: (() -> Void)?
    var onRefreshHistory: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private var nextAppearanceIcon: String {
        currentAppearance == .light ? "moon" : "sun.max"
    }

    var body: some View {
        let items = store.sidebarItems

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if !items.pinned.isEmpty { rows(items.pinned) }
                    if !items.pinned.isEmpty && !items.regular.isEmpty {
                        sectionDivider
                            .padding(.vertical, DS.Space.xs)
                    }
                    if !items.regular.isEmpty { rows(items.regular) }

                    if items.pinned.isEmpty && items.regular.isEmpty {
                        if store.query.isEmpty {
                            emptyWorkspaceHint
                        } else {
                            Text("没有匹配的会话或项目")
                                .font(DS.Typography.control)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.top, DS.Space.xs)
                .padding(.bottom, DS.Space.lg)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .safeAreaInset(edge: .top, spacing: DS.Space.xs) {
                if onRefreshHistory != nil {
                    HStack {
                        SearchField("搜索会话、目录或 ID", text: $store.query)
                    }
                    .padding(.horizontal, DS.Space.lg)
                }
            }
            .onChange(of: store.current.id) {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(store.current.id)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footerBar
        }
    }

    private func rows(_ items: [WorkbenchStore.SidebarItem]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(items) { item in
                switch item {
                case .folder(let project):
                    ProjectFolderGroup(project: project, store: store)
                case .chat(let chat):
                    SidebarChatTabRow(chat: chat, store: store, standalone: true)
                        .id(chat.id)
                }
            }
            .reorderable()
        }
        .reorderContainer(
            for: WorkbenchStore.SidebarItem.self,
            isEnabled: store.query.isEmpty && store.renamingChatID == nil && store.renamingProjectOriginalName == nil
        ) { difference in
            switch difference.destination.position {
            case .before(let target):
                store.moveSidebarItems(difference.sources, before: target)
            case .end:
                store.moveSidebarItems(difference.sources, before: nil)
            }
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
            .padding(.horizontal, DS.Space.lg)
    }

    private var footerBar: some View {
        GlassEffectContainer(spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.xxs) {
                    IconButton("gearshape", label: "设置  ⌘,") {
                        onOpenSettings?()
                    }

                    IconButton(nextAppearanceIcon, label: "切换外观") {
                        theme = currentAppearance == .light ? .dark : .light
                    }

                    if let onRefreshHistory {
                        if store.refreshingHistory {
                    ProgressView().controlSize(.small).accessibilityLabel("正在刷新会话列表")
                } else if let error = store.historyError {
                    IconButton("exclamationmark.triangle", label: "会话列表刷新失败，点击重试", action: onRefreshHistory)
                        .help(error)
                } else {
                    IconButton("arrow.clockwise", label: "刷新 Antigravity 会话", action: onRefreshHistory)
                }
                    }
                    if let onOpenDesignLab {
                        IconButton("flask", label: "规范总览  ⇧⌘D", action: onOpenDesignLab)
                    }
                }
                .padding(.horizontal, DS.Space.xs)
                .frame(height: DS.Size.controlMd)
                .dsGlass(DS.Glass.control)

                Spacer(minLength: 0)

                IconButton("folder.badge.plus", label: "添加项目目录", style: .glass) {
                    guard let directory = chooseProjectDirectory() else { return }
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        store.addProject(directory)
                    }
                }
            }
            .padding(.horizontal, DS.Space.md)
            .padding(.top, DS.Space.xs)
            .padding(.bottom, DS.Space.md)
        }
    }

    private var emptyWorkspaceHint: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            Text("暂无项目与对话")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.contentPrimary)
            Text("点击右上角发起独立聊天，或点击右下角添加本地项目文件夹。")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.Space.lg)
    }
}

private struct ProjectFolderGroup: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: WorkspaceProject
    @Bindable var store: WorkbenchStore
    @State private var headerHovered = false
    @State private var emptyRowHovered = false

    private var isExpanded: Bool {
        store.isProjectExpanded(project.name)
    }

    private var isCurrentProject: Bool {
        !store.current.isPinned && store.current.project == project.name
    }

    private var isRenaming: Bool {
        store.renamingProjectOriginalName == project.name
    }

    private var sessions: [Conversation] {
        store.folderSessions(in: project.name)
    }

    private var waitingCount: Int {
        sessions.filter(\.waiting).count
    }

    private var containerBackground: Color {
        if isExpanded || isCurrentProject {
            return project.folderTint.backgroundWash
        }
        if headerHovered {
            return DS.Color.surfaceHover
        }
        return Color.clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            projectHeaderRow

            if isExpanded {
                if project.directoryMissing {
                    missingDirectoryBanner
                } else if sessions.isEmpty {
                    emptyFolderRow
                } else {
                    ForEach(sessions) { chat in
                        SidebarChatTabRow(
                            chat: chat,
                            store: store,
                            standalone: false
                        )
                        .id(chat.id)
                    }
                }
            }
        }
        .padding(DS.Space.xs)
        .background(containerBackground, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private var projectHeaderRow: some View {
        SidebarRow(
            project.name,
            selected: false,
            density: .regular,
            selectionAppearance: .headerOnly,
            isEditing: isRenaming,
            editingText: $store.renamingProjectDraft,
            onCommitEdit: { store.commitRenamingProject() },
            onCancelEdit: { store.cancelRenamingProject() },
            onHoverChange: { headerHovered = $0 },
            action: {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.toggleProject(project.name)
                }
            },
            leading: {
                Image(systemName: project.directoryMissing ? "exclamationmark.triangle.fill" : "folder")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(project.directoryMissing ? DS.Color.statusWarning : project.folderTint.swiftUIColor)
                    .frame(width: DS.Size.iconLg)
            },
            trailing: {
                HStack(spacing: DS.Space.xxs) {
                    if !isExpanded && waitingCount > 0 && !headerHovered {
                        Image(systemName: "hand.raised.fill")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.statusWarning)
                            .help("\(waitingCount) 项等待审批")
                    }

                    if !project.directoryMissing && headerHovered {
                        IconButton("square.and.pencil", label: "在 \(project.name) 中新建聊天", size: .mini) {
                            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                                store.newChat(in: project.name)
                            }
                        }
                    }
                }
            }
        )
        .help("\(project.path)（右键可切换文件夹颜色与操作）")
        .onSecondaryClick { screenPoint, window in
            let targetName = project.name
            let activeStore = store
            let scheme = colorScheme
            FloatingContextMenuPresenter.shared.present(
                at: screenPoint,
                parentWindow: window,
                colorScheme: scheme
            ) { dismiss in
                FolderContextMenuCard(
                    projectName: targetName,
                    store: activeStore,
                    onDismiss: dismiss
                )
            }
        }
    }

    private var emptyFolderRow: some View {
        Button {
            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                store.newChat(in: project.name)
            }
        } label: {
            HStack(spacing: DS.Space.sm) {
                Text("暂无对话")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer()
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: "plus")
                    Text("新聊天")
                }
                .font(DS.Typography.captionMedium)
                .foregroundStyle(emptyRowHovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlMd)
            .background(
                emptyRowHovered ? DS.Color.surfaceHover : Color.clear,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { emptyRowHovered = $0 }
    }

    private var missingDirectoryBanner: some View {
        HStack(spacing: DS.Space.sm) {
            Text("目录已移动，历史只读")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            Spacer(minLength: DS.Space.xxs)
            ActionButton("定位", variant: .secondary) {
                if let url = chooseProjectDirectory() { store.relocateProject(project.name, to: url) }
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.xs)
    }
}

private struct SidebarChatTabRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: Conversation
    @Bindable var store: WorkbenchStore
    let standalone: Bool
    @State private var rowHovered = false

    private var isSelected: Bool {
        store.current.id == chat.id
    }

    private var isRenaming: Bool {
        store.renamingChatID == chat.id
    }

    private var tooltipText: String {
        if let project = chat.project {
            return "\(chat.agent.rawValue) (\(chat.model)) · \(project) · \(chat.title)"
        }
        let directory = chat.native?.cwd ?? "无项目分组"
        return "\(chat.agent.rawValue) (\(chat.model)) · \(directory) · \(chat.title)"
    }

    var body: some View {
        VStack(spacing: 0) {
            SidebarRow(
                chat.title,
                selected: isSelected,
                density: .regular,
                selectionAppearance: .elevatedCard,
                fadesOverflow: true,
                isEditing: isRenaming,
                editingText: $store.renamingChatDraft,
                onCommitEdit: { store.commitRenamingChat() },
                onCancelEdit: { store.cancelRenamingChat() },
                onHoverChange: { rowHovered = $0 },
                action: {
                    store.current = chat
                },
                leading: {
                    AgentBadge(agent: chat.agent, model: chat.model, isRunning: chat.running, style: .mark)
                },
                trailing: {
                    trailingContent
                }
            )
            .help(tooltipText)
        }
        .padding(.horizontal, standalone ? DS.Space.xs : 0)
        .onSecondaryClick { screenPoint, window in
            let targetChat = chat
            let activeStore = store
            let scheme = colorScheme
            FloatingContextMenuPresenter.shared.present(
                at: screenPoint,
                parentWindow: window,
                colorScheme: scheme
            ) { dismiss in
                ChatContextMenuCard(
                    chat: targetChat,
                    store: activeStore,
                    onDismiss: dismiss
                )
            }
        }
    }

    @ViewBuilder
    private var trailingContent: some View {
        if rowHovered {
            HStack(spacing: DS.Space.xxs) {
                IconButton("archivebox", label: "归档会话", size: .mini) {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        store.archiveChat(chat)
                    }
                }
                IconButton(
                    chat.isPinned ? "pin.fill" : "pin",
                    label: chat.isPinned ? "取消置顶聊天" : "置顶聊天到顶部",
                    size: .mini
                ) {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        store.togglePin(chat)
                    }
                }
            }
        } else if chat.waiting {
            Image(systemName: "hand.raised.fill")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.statusWarning)
                .help("等待审批")
        } else if chat.running {
            ProgressView()
                .controlSize(.mini)
        }
    }
}
