import AppKit
import SwiftUI

struct RightSidebarView: View {
    let store: WorkbenchStore
    let chat: Conversation
    let settings: AppSettings
    @Bindable var controller: RightSidebarController
    let layout: RightSidebarLayout
    var detailWidth: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var lastTabClick: (id: String, instant: ContinuousClock.Instant)?

    private var context: InspectorWorkspace {
        let folder = chat.project.flatMap { name in store.workspaceProjects.first { $0.name == name } }
        return InspectorWorkspace(
            chatID: chat.id,
            path: store.resolvedWorkspacePath(for: chat),
            missing: folder?.directoryMissing == true
        )
    }

    var body: some View {
        let key = SessionInspectorCache.Key(chat: chat, root: context.path)
        GeometryReader { proxy in
            let effectiveDetailWidth = detailWidth ?? layout.windowWidth
            let canShowTree = layout.embeddedTreeVisible(
                preferred: true,
                rightPresented: true,
                userMaximized: controller.isPanelMaximized,
                detailWidth: effectiveDetailWidth
            )
            let treeVisible = layout.embeddedTreeVisible(
                preferred: settings.isEmbeddedTreePresented,
                rightPresented: true,
                userMaximized: controller.isPanelMaximized,
                detailWidth: effectiveDetailWidth
            )
            let maxTreeWidth = layout.embeddedTreeMaxWidth(panelWidth: proxy.size.width)
            let renderedTreeWidth = layout.embeddedTreeWidth(preferred: settings.embeddedTreeWidth,
                                                             panelWidth: proxy.size.width)

            VStack(spacing: 0) {
                tabBar
                Divider()
                HStack(spacing: 0) {
                    activeStage(showTreeToggle: canShowTree, isTreePresented: treeVisible)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()

                    if treeVisible {
                        InspectorResizeHandle(
                            axis: .horizontal,
                            value: renderedTreeWidth,
                            limits: DS.Size.embeddedTreeMinWidth...maxTreeWidth
                        ) {
                            settings.embeddedTreeWidth = $0
                        }
                        RightSidebarFilesTabView(
                            controller: controller,
                            chat: chat,
                            store: store,
                            settings: settings
                        )
                        .frame(width: renderedTreeWidth)
                        .transition(reduced ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                if let notice = controller.notice {
                    Text(notice)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(.horizontal, DS.Space.lg)
                        .padding(.vertical, DS.Space.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.Color.surfaceShell)
                }
            }
            .onChange(of: treeVisible, initial: true) { _, visible in
                controller.setTreeVisible(visible)
            }
        }
        .background(DS.Color.surfaceCanvas)
        .clipped()
        .onChange(of: context, initial: true) { _, value in
            controller.bind(
                value,
                hidden: settings.showHiddenWorkspaceFiles,
                treeVisible: settings.isEmbeddedTreePresented,
                active: NSApp.isActive
            )
        }
        .task(id: key) { await controller.updateSession(chat, key: key) }
        .onChange(of: settings.showHiddenWorkspaceFiles) { _, value in controller.setHidden(value) }
        .onChange(of: chat.running) { running, now in if running && !now { controller.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if settings.isRightSidebarPresented { controller.setActive(true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            controller.setActive(false)
        }
        .onDisappear { controller.close() }
        .accessibilityIdentifier("workspace-inspector")
    }

    private var tabBar: some View {
        let duplicates = controller.tabs.duplicateFileNames
        return HStack(spacing: DS.Space.xs) {
            ScrollView(.horizontal) {
                HStack(spacing: DS.Space.xxs) {
                    ForEach(controller.tabs.tabs) { tab in
                        tabPill(tab, duplicates: duplicates)
                    }
                    IconButton("plus", label: "新建标签页", size: .mini) {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                            controller.openNewTab()
                        }
                    }
                    .help("新建标签页")
                    .accessibilityIdentifier("workbench-new-tab")
                }
                .padding(.horizontal, DS.Space.sm)
            }
            .scrollIndicators(.hidden)

            HStack(spacing: DS.Space.xxs) {
                if layout.tier == .maximizedPanel {
                    ActionButton("返回对话", systemImage: "bubble.left", variant: .secondary, size: .compact) {
                        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                            settings.isRightSidebarPresented = false
                        }
                    }
                } else {
                    let maximized = controller.isPanelMaximized
                    IconButton(
                        maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        label: maximized ? "还原左右分栏" : "最大化右侧工作台",
                        size: .mini
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                            controller.isPanelMaximized.toggle()
                        }
                    }
                    .help(maximized ? "还原左右分栏" : "最大化右侧工作台")
                }
            }
            .padding(.trailing, DS.Space.sm)
        }
        .frame(height: DS.Size.workbenchTabbarHeight)
        .background(DS.Color.surfaceShell)
    }

    private func tabPill(_ tab: RightWorkbenchTab, duplicates: Set<String>) -> some View {
        let selected = controller.tabs.activeID == tab.id
        let title = tab.displayTitle(duplicates: duplicates)
        return HStack(spacing: DS.Space.xxs) {
            Button {
                handleTabClick(tab)
            } label: {
                HStack(spacing: DS.Space.xs) {
                    tabLeadingIcon(tab)
                    Text(title)
                        .font(selected ? DS.Typography.controlMedium : DS.Typography.control)
                        .italic(!tab.isPinned)
                        .foregroundStyle(selected ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                        .lineLimit(1)
                    tabTrailingBadge(tab)
                }
                .padding(.leading, DS.Space.sm)
                .padding(.trailing, DS.Space.xxs)
                .frame(height: DS.Size.controlSm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            IconButton("xmark", label: "关闭 \(title)", size: .mini) {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                    controller.closeTab(tab.id)
                }
            }
        }
        .padding(.trailing, DS.Space.xxs)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(DS.Color.surfaceCanvas)
                    .dsShadow(DS.Shadow.canvas)
            }
        }
        .help(tab.filePath.map { !$0.isEmpty && !tab.isPinned ? "\($0)（临时预览，双击固定）" : $0 } ?? title)
        .contextMenu {
            if !tab.isPinned {
                Button("固定标签页") { controller.pinTab(tab.id) }
                Divider()
            }
            Button("关闭标签页") { controller.closeTab(tab.id) }
            if controller.tabs.tabs.count > 1 {
                Button("关闭其他标签页") { controller.closeOtherTabs(keeping: tab.id) }
                Button("全部关闭") { controller.closeAllTabs() }
            }
        }
        .accessibilityIdentifier("workbench-tab-\(tab.id)")
    }

    @ViewBuilder private func tabLeadingIcon(_ tab: RightWorkbenchTab) -> some View {
        switch tab.kind {
        case .newTab:
            Image(systemName: "plus")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.accent)
        case let .file(path):
            WorkspaceFileIcon(name: (path as NSString).lastPathComponent,
                              isDirectory: false, isExpanded: false, isSymbolic: false)
        case .changes:
            Image(systemName: "plus.forwardslash.minus")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.accent)
        case .outline:
            Image(systemName: "list.bullet.indent")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.accent)
        }
    }

    @ViewBuilder private func tabTrailingBadge(_ tab: RightWorkbenchTab) -> some View {
        switch tab.kind {
        case .changes where controller.totalChangeCount > 0:
            Text("\(controller.totalChangeCount)")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
        case .outline where controller.session.outline.hasActivity:
            InspectorDot(color: DS.Color.accent, label: "有正在进行的任务")
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func activeStage(showTreeToggle: Bool, isTreePresented: Bool) -> some View {
        let toggleAction = {
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                settings.isEmbeddedTreePresented.toggle()
            }
        }
        if let activeTab = controller.tabs.activeTab {
            switch activeTab.kind {
            case .newTab:
                NewTabLaunchpadView(
                    controller: controller,
                    chat: chat,
                    store: store,
                    isEmptyPanel: false,
                    showTreeToggle: showTreeToggle,
                    isTreePresented: isTreePresented,
                    toggleTree: toggleAction
                )
            case let .file(path):
                WorkspaceFilePreviewTabView(
                    tab: activeTab,
                    path: path,
                    controller: controller,
                    chat: chat,
                    showTreeToggle: showTreeToggle,
                    isTreePresented: isTreePresented,
                    toggleTree: toggleAction
                )
            case .changes:
                RightSidebarChangesTabView(
                    tab: activeTab,
                    controller: controller,
                    chat: chat,
                    store: store,
                    showTreeToggle: showTreeToggle,
                    isTreePresented: isTreePresented,
                    toggleTree: toggleAction
                )
            case .outline:
                RightSidebarOutlineTabView(
                    outline: controller.session.outline,
                    navigation: controller.navigation,
                    workspaceRoot: controller.root,
                    showTreeToggle: showTreeToggle,
                    isTreePresented: isTreePresented,
                    toggleTree: toggleAction,
                    openFile: { path in controller.openFile(path, pin: true) },
                    jump: controller.jumpToTranscript
                )
            }
        } else {
            NewTabLaunchpadView(
                controller: controller,
                chat: chat,
                store: store,
                isEmptyPanel: true,
                showTreeToggle: showTreeToggle,
                isTreePresented: isTreePresented,
                toggleTree: toggleAction
            )
        }
    }

    private func handleTabClick(_ tab: RightWorkbenchTab) {
        let now = ContinuousClock.now
        if let lastTabClick, lastTabClick.id == tab.id, now - lastTabClick.instant <= .milliseconds(350) {
            self.lastTabClick = nil
            if !tab.isPinned { controller.pinTab(tab.id) }
        } else {
            self.lastTabClick = (tab.id, now)
            controller.activateTab(tab.id)
        }
    }
}
