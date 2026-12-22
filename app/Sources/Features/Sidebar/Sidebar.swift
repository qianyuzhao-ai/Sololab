import SwiftUI

struct Sidebar: View {
    @Environment(\.colorScheme) private var currentAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var showsTrafficLightInset = true
    let onToggleSidebar: () -> Void
    var onOpenSettings: (() -> Void)?

    @State private var newChatHovered = false

    private var nextAppearanceIcon: String {
        currentAppearance == .light ? "moon" : "sun.max"
    }

    var body: some View {
        let allProjects = store.allWorkspaceProjects
        let pinnedRoots = allProjects.filter(\.isPinnedRoot)
        let regularProjects = allProjects.filter { !$0.isPinnedRoot }

        VStack(spacing: 0) {
            topChromeBar

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if !pinnedRoots.isEmpty {
                        ForEach(pinnedRoots) { rootProject in
                            ProjectFolderGroup(project: rootProject, store: store)
                        }

                        sectionDivider
                            .padding(.vertical, DS.Space.xs)
                    }

                    newChatRow

                    ForEach(regularProjects) { project in
                        ProjectFolderGroup(project: project, store: store)
                    }

                    if allProjects.isEmpty {
                        emptyWorkspaceHint
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.top, DS.Space.xs)
                .padding(.bottom, DS.Space.lg)
            }

            sectionDivider

            footerBar
        }
    }

    private var topChromeBar: some View {
        HStack(spacing: DS.Space.xs) {
            if showsTrafficLightInset {
                Color.clear
                    .frame(width: DS.Size.trafficLightInset, height: DS.Size.barTop)
            } else {
                Spacer().frame(width: DS.Space.sm)
            }

            IconButton("sidebar.leading", label: "切换侧边栏  ⌃⌘S", action: onToggleSidebar)

            Spacer()

            IconButton("folder.badge.plus", label: "添加项目文件夹") {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.addDemoProject()
                }
            }
        }
        .padding(.trailing, DS.Space.md)
        .frame(height: DS.Size.barTop)
        .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
    }

    private var newChatRow: some View {
        Button {
            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                store.newChat(store.current.agent)
            }
        } label: {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "plus")
                    .font(DS.Typography.controlMedium)
                    .frame(width: DS.Size.iconLg)
                Text("新聊天")
                    .font(DS.Typography.controlMedium)
                Spacer()
            }
            .foregroundStyle(newChatHovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
            .padding(.horizontal, DS.Space.lg)
            .frame(height: DS.Size.rowSidebar)
            .background(
                newChatHovered ? DS.Color.surfaceHover : Color.clear,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { newChatHovered = $0 }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
            .padding(.horizontal, DS.Space.lg)
    }

    private var footerBar: some View {
        HStack(spacing: DS.Space.sm) {
            IconButton("gearshape", label: "偏好设置  ⌘,") {
                onOpenSettings?()
            }
            Spacer()
            IconButton(nextAppearanceIcon, label: "切换外观") {
                theme = currentAppearance == .light ? .dark : .light
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm)
    }

    private var emptyWorkspaceHint: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            Text("尚未添加项目文件夹")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.contentPrimary)
            Text("点击右上角文件夹图标打开本地代码目录。")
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

    private var isExpanded: Bool {
        store.isProjectExpanded(project.name)
    }

    private var isCurrentProject: Bool {
        store.current.project == project.name
    }

    private var sessions: [Conversation] {
        store.sessions(in: project.name)
    }

    private var waitingCount: Int {
        sessions.filter(\.waiting).count
    }

    private var folderTintColor: Color {
        switch project.folderTint {
        case .neutral: DS.Color.contentSecondary
        case .pine: DS.Color.agentCodex
        case .iris: DS.Color.agentPi
        case .terracotta: DS.Color.agentAntigravity
        case .cobalt: DS.Color.agentGrok
        }
    }

    private var containerBackground: Color {
        if isExpanded {
            return DS.Color.surfaceSunken
        }
        if isCurrentProject {
            return DS.Color.surfaceSelected
        }
        if headerHovered {
            return DS.Color.surfaceHover
        }
        return Color.clear
    }

    private var showsCreateButton: Bool {
        !project.directoryMissing && (isExpanded || headerHovered || isCurrentProject)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            projectHeaderRow

            if isExpanded {
                if project.directoryMissing {
                    missingDirectoryBanner
                }

                ForEach(sessions) { chat in
                    ProjectConversationRow(chat: chat, store: store)
                }
            }
        }
        .padding(DS.Space.xs)
        .background(containerBackground, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private var projectHeaderRow: some View {
        HStack(spacing: DS.Space.xs) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.toggleProject(project.name)
                }
            } label: {
                HStack(spacing: DS.Space.md) {
                    Image(systemName: project.directoryMissing ? "exclamationmark.triangle.fill" : "folder")
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(project.directoryMissing ? DS.Color.statusWarning : folderTintColor)
                        .frame(width: DS.Size.iconLg)

                    Text(project.name)
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: DS.Space.xxs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(project.path)

            if !isExpanded && waitingCount > 0 {
                Image(systemName: "hand.raised.fill")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.statusWarning)
                    .help("\(waitingCount) 项等待审批")
            }

            if showsCreateButton {
                IconButton("square.and.pencil", label: "在 \(project.name) 中新建聊天") {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        store.newChat(in: project.name)
                    }
                }
            }
        }
        .padding(.leading, DS.Space.md)
        .padding(.trailing, DS.Space.xxs)
        .frame(height: DS.Size.rowSidebar)
        .onHover { headerHovered = $0 }
    }

    private var missingDirectoryBanner: some View {
        HStack(spacing: DS.Space.sm) {
            Text("目录已移动，历史只读")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            Spacer(minLength: DS.Space.xxs)
            ActionButton("定位", variant: .secondary) {
                store.relocateProject(project.name)
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.xs)
    }
}

private struct ProjectConversationRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: Conversation
    @Bindable var store: WorkbenchStore
    @State private var rowHovered = false

    private var isSelected: Bool {
        store.current.id == chat.id
    }

    var body: some View {
        SidebarRow(
            chat.title,
            selected: isSelected,
            density: .regular,
            selectionAppearance: .elevatedCard,
            fadesOverflow: true,
            onHoverChange: { rowHovered = $0 },
            action: {
                store.current = chat
            },
            leading: {
                AgentBadge(agent: chat.agent, isRunning: chat.running, style: .mark)
            },
            trailing: {
                trailingContent
            }
        )
        .help("\(chat.agent.rawValue) · \(chat.title)")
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
                    label: chat.isPinned ? "取消置顶" : "置顶会话",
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
        } else if chat.isPinned {
            Image(systemName: "pin.fill")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
        }
    }
}
