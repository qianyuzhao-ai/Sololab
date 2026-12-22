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
    @AppStorage("sidebar.projectsExpanded") private var projectsExpanded = true
    @AppStorage("sidebar.recentExpanded") private var recentExpanded = true
    @State private var revealProjects = false
    @State private var revealRecent = false
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var onOpenDesignLab: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private var nextAppearanceIcon: String {
        currentAppearance == .light ? "moon" : "sun.max"
    }

    var body: some View {
        let items = store.sidebarItems

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if let error = store.historyError {
                        Label("部分 CLI 同步不可用", systemImage: "exclamationmark.triangle")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.bottom, DS.Space.xs)
                            .help(error)
                    }
                    if !items.pinned.isEmpty { rows(items.pinned, pinned: true) }
                    if !items.regular.isEmpty { rows(items.regular, pinned: false) }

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
            .onChange(of: store.query.isEmpty) { _, empty in
                revealProjects = !empty
                revealRecent = !empty
            }
            .onChange(of: store.current.id) {
                if store.current.project == nil && !store.current.isPinned {
                    revealRecent = true
                }
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(store.current.id)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footerBar
        }
    }

    private func rows(_ items: [WorkbenchStore.SidebarItem], pinned: Bool) -> some View {
        let folders = items.prefix(while: \.id.isFolder)
        let chats = items.dropFirst(folders.count)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            if !folders.isEmpty {
                if !pinned {
                    sectionHeader("项目", expanded: $projectsExpanded, reveal: $revealProjects)
                }
                if pinned || projectsExpanded || revealProjects {
                    projectRows(folders)
                }
            }
            if !chats.isEmpty {
                if !pinned {
                    sectionHeader("最近", expanded: $recentExpanded, reveal: $revealRecent)
                } else if !folders.isEmpty {
                    sectionDivider.padding(.vertical, DS.Space.xs)
                }
                if pinned || recentExpanded || revealRecent {
                    ForEach(chats) { item in
                        if case .chat(let chat) = item {
                            SidebarChatTabRow(chat: chat, store: store, standalone: true)
                                .id(chat.id)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String, expanded: Binding<Bool>, reveal: Binding<Bool>) -> some View {
        // Search and creation can reveal a group without overwriting the saved preference.
        let visible = expanded.wrappedValue || reveal.wrappedValue
        return SidebarRow(title, density: .compact, action: {
            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                reveal.wrappedValue = false
                expanded.wrappedValue = !visible
            }
        }, leading: {
            Image(systemName: "chevron.right")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .frame(width: DS.Size.iconLg)
                .rotationEffect(.degrees(visible ? 90 : 0))
                .accessibilityHidden(true)
        })
        .accessibilityLabel(visible ? "折叠" + title : "展开" + title)
    }

    private func projectRows(_ folders: ArraySlice<WorkbenchStore.SidebarItem>) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ForEach(folders) { item in
                if case .folder(let project) = item {
                    ProjectFolderGroup(project: project, store: store)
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
                IconButton("gearshape", label: "设置  ⌘,", style: .glass) {
                    onOpenSettings?()
                }

                SearchField("搜索", text: $store.query, style: .glass)
                    .help("搜索会话、目录或 ID")

                IconButton("folder.badge.plus", label: "添加项目目录", style: .glass) {
                    guard let directory = chooseProjectDirectory() else { return }
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        store.addProject(directory)
                        revealProjects = true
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
        .nativeContextMenu(isEnabled: !isRenaming) {
            SidebarNativeMenus.folderMenu(for: project, store: store)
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
        .nativeContextMenu(isEnabled: !isRenaming) {
            SidebarNativeMenus.chatMenu(for: chat, store: store)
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
