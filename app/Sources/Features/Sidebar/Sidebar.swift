import SwiftUI

struct Sidebar<Controls: View>: View {
    @Environment(\.colorScheme) private var currentAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var searchFocus: FocusState<Bool>.Binding
    var showsTrafficLightInset = true
    @ViewBuilder let controls: () -> Controls

    private var nextAppearanceIcon: String {
        currentAppearance == .light ? "moon" : "sun.max"
    }

    private var searchPlaceholder: String {
        store.sidebarMode == .chats ? "搜索项目会话" : "筛选项目文件"
    }

    var body: some View {
        let allProjects = store.allWorkspaceProjects
        let chatResults = store.results

        VStack(spacing: 0) {
            topToolbar

            VStack(spacing: DS.Space.sm) {
                navigatorSwitcher
                SearchField(searchPlaceholder, text: $store.query, shortcut: "⌘K", focus: searchFocus) {
                    handleSearchSubmit(projects: allProjects, chatResults: chatResults)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.bottom, DS.Space.md)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    let visibleProjects = filteredProjects(from: allProjects, chatResults: chatResults)

                    ForEach(visibleProjects) { project in
                        SidebarProjectSection(
                            project: project,
                            store: store,
                            sessions: chatResults.filter { $0.project == project.name },
                            files: store.filteredFiles(in: project),
                            searchFocus: searchFocus
                        )
                    }

                    if visibleProjects.isEmpty {
                        emptyListState(hasProjects: !allProjects.isEmpty)
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.bottom, DS.Space.md)
            }

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            footerBar(projectCount: allProjects.count)
        }
    }

    private var topToolbar: some View {
        HStack(spacing: DS.Space.xs) {
            if showsTrafficLightInset {
                Color.clear
                    .frame(width: DS.Size.trafficLightInset, height: DS.Size.barTop)
            }
            Spacer()
            controls()
        }
        .padding(.trailing, DS.Space.lg)
        .frame(height: DS.Size.barTop)
        .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
    }

    private var navigatorSwitcher: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(SidebarMode.allCases, id: \.self) { mode in
                let isSelected = store.sidebarMode == mode
                Button {
                    store.sidebarMode = mode
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: mode == .chats ? "bubble.left.and.bubble.right" : "folder")
                            .font(DS.Typography.caption)
                        Text(mode.rawValue)
                            .font(DS.Typography.captionMedium)
                        if mode == .chats && store.waitingCount > 0 && store.sidebarMode != .chats {
                            HStack(spacing: DS.Space.xxs) {
                                Image(systemName: "hand.raised.fill")
                                Text("\(store.waitingCount)")
                                    .monospacedDigit()
                            }
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.statusWarning)
                        }
                    }
                    .foregroundStyle(isSelected ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: DS.Size.controlSm - DS.Space.xs)
                    .background(
                        isSelected ? DS.Color.surfaceRaised : Color.clear,
                        in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到\(mode.rawValue)列表")
            }
        }
        .padding(DS.Space.xxs)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private func footerBar(projectCount: Int) -> some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
            Text(footerSummary(projectCount: projectCount))
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            Spacer()
            IconButton(nextAppearanceIcon, label: "切换外观") {
                theme = currentAppearance == .light ? .dark : .light
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
    }

    private func footerSummary(projectCount: Int) -> String {
        if store.runningCount > 0 {
            return "\(projectCount) 个项目 · \(store.runningCount) 运行中"
        }
        return "\(projectCount) 个项目"
    }

    @ViewBuilder
    private func emptyListState(hasProjects: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if !store.query.isEmpty {
                Text(store.sidebarMode == .chats ? "没有匹配的会话" : "没有匹配的文件")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("未找到包含“\(store.query)”的条目")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ActionButton("清除筛选", variant: .secondary) {
                    store.query = ""
                }
            } else if !hasProjects {
                Text("尚未添加工作区项目")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("打开本地代码目录后即可浏览文件并发起 Agent 会话。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filteredProjects(from projects: [WorkspaceProject], chatResults: [Conversation]) -> [WorkspaceProject] {
        guard !store.query.isEmpty else { return projects }
        return projects.filter { project in
            switch store.sidebarMode {
            case .chats:
                return chatResults.contains { $0.project == project.name }
            case .files:
                return !store.filteredFiles(in: project).isEmpty
            }
        }
    }

    private func handleSearchSubmit(projects: [WorkspaceProject], chatResults: [Conversation]) {
        switch store.sidebarMode {
        case .chats:
            if let first = chatResults.first {
                store.current = first
                store.query = ""
                searchFocus.wrappedValue = false
            }
        case .files:
            for project in projects {
                if let firstLeaf = firstFileLeaf(in: store.filteredFiles(in: project)) {
                    store.selectedFileID = firstLeaf.id
                    searchFocus.wrappedValue = false
                    break
                }
            }
        }
    }

    private func firstFileLeaf(in nodes: [ProjectFileNode]) -> ProjectFileNode? {
        for node in nodes {
            if let children = node.children {
                if let found = firstFileLeaf(in: children) { return found }
            } else {
                return node
            }
        }
        return nil
    }
}

private struct SidebarProjectSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: WorkspaceProject
    @Bindable var store: WorkbenchStore
    let sessions: [Conversation]
    let files: [ProjectFileNode]
    var searchFocus: FocusState<Bool>.Binding
    @State private var headerHovered = false

    private var isCollapsed: Bool {
        store.query.isEmpty && store.isProjectCollapsed(project.name)
    }

    private var projectWaitingCount: Int {
        sessions.filter(\.waiting).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            projectHeader

            if !isCollapsed {
                if project.directoryMissing {
                    missingDirectoryBanner
                }

                switch store.sidebarMode {
                case .chats:
                    chatRows
                case .files:
                    fileRows
                }
            }
        }
        .padding(.top, DS.Space.sm)
    }

    private var projectHeader: some View {
        HStack(spacing: DS.Space.xs) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.toggleProject(project.name)
                }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chevron.right")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: DS.Size.iconSm)

                    if project.directoryMissing {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.statusWarning)
                    }

                    Text(project.name)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(headerHovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: DS.Space.xxs) {
                        Image(systemName: "arrow.triangle.branch")
                        Text(project.branch)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)

                    Spacer(minLength: DS.Space.xxs)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(project.name) (\(project.path)) · 分支 \(project.branch)")

            if isCollapsed && projectWaitingCount > 0 {
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: "hand.raised.fill")
                    Text("\(projectWaitingCount)")
                        .monospacedDigit()
                }
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.statusWarning)
            } else if headerHovered && !project.directoryMissing {
                IconButton("plus", label: "在 \(project.name) 中新建会话") {
                    store.newChat(in: project.name)
                }
            }
        }
        .padding(.leading, DS.Space.sm)
        .padding(.trailing, DS.Space.xxs)
        .frame(height: DS.Size.controlSm)
        .onHover { headerHovered = $0 }
    }

    private var missingDirectoryBanner: some View {
        HStack(spacing: DS.Space.sm) {
            Text("目录未找到，仅可只读浏览历史")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(2)
            Spacer(minLength: DS.Space.xs)
            ActionButton("定位", variant: .secondary) {
                store.relocateProject(project.name)
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        .padding(.horizontal, DS.Space.xs)
        .padding(.bottom, DS.Space.xxs)
    }

    @ViewBuilder
    private var chatRows: some View {
        if sessions.isEmpty {
            SidebarRow(
                "新建会话…",
                systemImage: "plus",
                selected: false,
                density: .compact
            ) {
                store.newChat(in: project.name)
            }
            .disabled(project.directoryMissing)
        } else {
            ForEach(sessions) { chat in
                SidebarRow(
                    chat.title,
                    selected: store.current.id == chat.id,
                    density: .regular,
                    action: {
                        store.current = chat
                        searchFocus.wrappedValue = false
                    },
                    leading: {
                        AgentBadge(agent: chat.agent, isRunning: chat.running)
                    },
                    trailing: {
                        chatTrailingStatus(for: chat)
                    }
                )
                .help("\(chat.agent.rawValue) · \(chat.title)")
            }
        }
    }

    @ViewBuilder
    private func chatTrailingStatus(for chat: Conversation) -> some View {
        HStack(spacing: DS.Space.xs) {
            if chat.origin == .cliHistory {
                Text("CLI")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            } else if chat.origin == .interrupted {
                HStack(spacing: DS.Space.xxs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(DS.Color.statusWarning)
                    Text("中断")
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                .font(DS.Typography.caption)
            }
            if chat.waiting {
                Image(systemName: "hand.raised.fill")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.statusWarning)
                    .help("等待审批")
            }
            if chat.running {
                ProgressView()
                    .controlSize(.mini)
            }
        }
    }

    @ViewBuilder
    private var fileRows: some View {
        if files.isEmpty {
            Text(project.directoryMissing ? "重新定位目录后可浏览项目文件" : "此项目暂无可显示的文件")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
                .padding(.horizontal, DS.Space.lg)
                .padding(.vertical, DS.Space.sm)
        } else {
            ForEach(flattenedFiles(from: files, depth: 0), id: \.node.id) { item in
                if item.node.isFolder {
                    let expanded = store.isFolderExpanded(item.node.id)
                    SidebarRow(
                        item.node.name,
                        selected: false,
                        density: .compact,
                        indentation: item.depth,
                        action: {
                            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                                store.toggleFolder(item.node.id)
                            }
                        },
                        leading: {
                            HStack(spacing: DS.Space.xs) {
                                Image(systemName: "chevron.right")
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(DS.Color.contentTertiary)
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                                    .frame(width: DS.Size.iconSm)
                                Image(systemName: expanded ? "folder.fill" : "folder")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                    .frame(width: DS.Size.iconMd)
                            }
                        }
                    )
                    .help(item.node.id)
                } else {
                    SidebarRow(
                        item.node.name,
                        systemImage: item.node.icon,
                        selected: store.selectedFileID == item.node.id,
                        density: .compact,
                        indentation: item.depth,
                        badge: item.node.gitBadge
                    ) {
                        store.selectedFileID = item.node.id
                    }
                    .help(item.node.id)
                }
            }
        }
    }

    private func flattenedFiles(from nodes: [ProjectFileNode], depth: Int) -> [(node: ProjectFileNode, depth: Int)] {
        var out: [(ProjectFileNode, Int)] = []
        for node in nodes {
            out.append((node, depth))
            if let children = node.children, store.isFolderExpanded(node.id) {
                out.append(contentsOf: flattenedFiles(from: children, depth: depth + 1))
            }
        }
        return out
    }
}
