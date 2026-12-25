import AppKit
import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.openSettings) private var openSettings
    let store: WorkbenchStore
    let engine: RustCoreEngineClient
    let settings: AppSettings
    let notifications: NotificationCoordinator
    let quota: QuotaController
    let sessionSummary: SessionSummaryController
    var onTriggerScreenshot: (() -> Void)? = nil
    @State private var layout = RightSidebarLayout()
    @State var inspector = RightSidebarController()
    @State private var isFullScreen = false
    @State private var lab = false
    @State private var draftSave: Task<Void, Never>?
    @State private var deselectedReleaseTasks: [UUID: Task<Void, Never>] = [:]
    private var current: Conversation { store.current }

    private var themeBinding: Binding<ColorScheme?> {
        Binding(
            get: { settings.colorScheme },
            set: { scheme in
                switch scheme {
                case .light: settings.appearance = .light
                case .dark: settings.appearance = .dark
                case nil: settings.appearance = .system
                @unknown default: settings.appearance = .system
                }
            }
        )
    }

    var body: some View {
        Group {
            if let status = store.launchStatus {
                LaunchView(stage: status)
                    .transition(reduced ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            } else {
                workspace
            }
        }
        .frame(minWidth: DS.Size.windowMinWidth, minHeight: DS.Size.windowMinHeight)
        .background(WorkbenchWindowConfigurator(isFullScreen: $isFullScreen))
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            layout.resize(to: width)
        }
        .onChange(of: settings.isRightSidebarPresented) { _, presented in
            if !presented {
                layout.resetWorkbenchOverrides()
                inspector.close()
            }
        }
        .preferredColorScheme(settings.colorScheme)
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: store.launchStatus)
        .task {
            sessionSummary.engine = engine
            await notifications.prepare()
            let usageTask = Task { await quota.prefetchUsage() }
            await engine.start(
                autoSync: settings.autoRefreshHistory,
                onCatalogReady: { agent in
                    await quota.prefetchQuota(for: agent)
                },
                onAgentUnavailable: { agent, reason in
                    quota.recordUnavailable(reason, for: agent)
                },
                beforeFinish: {
                    await usageTask.value
                    quota.finishLaunchPrefetch()
                }
            )
        }
    }

    private var isLeftSidebarVisible: Bool {
        layout.leftVisible(
            rightPresented: settings.isRightSidebarPresented,
            userMaximized: inspector.isPanelMaximized
        )
    }

    private var workspace: some View {
        NavigationSplitView(columnVisibility: leftVisibility) {
            Sidebar(
                store: store,
                theme: themeBinding,
                onOpenSettings: { openSettings() }
            )
            .navigationSplitViewColumnWidth(
                min: DS.Size.sidebarMinWidth,
                ideal: DS.Size.sidebarWidth,
                max: layout.leftMaximum(rightPresented: settings.isRightSidebarPresented)
            )
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .background(
            Group {
                dynamicShortcutButton(for: .toggleSidebar) { toggleSidebar() }
                dynamicShortcutButton(for: .toggleRightSidebar) { presentInspector(!settings.isRightSidebarPresented) }
                dynamicShortcutButton(for: .toggleSessionSummary) {
                    sessionSummary.toggle(
                        for: current,
                        workspacePath: store.resolvedWorkspacePath(for: current)
                    )
                }
                dynamicShortcutButton(for: .newUngroupedChat) { store.newUngroupedChat() }
                dynamicShortcutButton(for: .openDesignLab) { lab = true }
            }
            .opacity(0)
            .accessibilityHidden(true)
        )
        .onChange(of: current.id) { oldID, newID in
            deselectedReleaseTasks[newID]?.cancel()
            deselectedReleaseTasks.removeValue(forKey: newID)
            if oldID != newID, let previous = store.chats.first(where: { $0.id == oldID }) {
                deselectedReleaseTasks[oldID]?.cancel()
                deselectedReleaseTasks[oldID] = Task { [weak previous] in
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    guard let previous, !Task.isCancelled, store.current.id != previous.id,
                          !previous.running, !previous.waiting else { return }
                    engine.releaseSession(previous)
                    deselectedReleaseTasks.removeValue(forKey: oldID)
                }
            }
            notifications.handleChatSelected(current)
            sessionSummary.handleChatSelected(
                current,
                workspacePath: store.resolvedWorkspacePath(for: current)
            )
            Task { [current] in await engine.sync(current, checkAccess: true) }
        }
        .onChange(of: current.running) { wasRunning, isRunning in
            if wasRunning && !isRunning {
                sessionSummary.handleTurnCompleted(
                    for: current,
                    workspacePath: store.resolvedWorkspacePath(for: current),
                    isCurrentChat: true
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            notifications.handleWorkbenchBecameActive()
            if settings.autoRefreshHistory && store.launchStatus == nil {
                Task { await engine.synchronizeRecent() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            engine.releaseIdleSessions()
        }
        .onChange(of: settings.autoRefreshHistory) { _, enabled in
            if enabled { Task { await engine.synchronizeRecent() } }
        }
        .onChange(of: current.draft) {
            draftSave?.cancel()
            draftSave = Task { [current] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                store.persist(current)
            }
        }
        .onChange(of: current.files) { store.persist(current) }
        .alert("工作区存储", isPresented: Binding(
            get: { store.storageError != nil },
            set: { if !$0 { store.storageError = nil } }
        )) {
            Button("好") { store.storageError = nil }
        } message: {
            Text(store.storageError ?? "")
        }
        .sheet(isPresented: $lab) {
            DesignLab()
                .environment(settings)
        }
    }

    private var leftVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isLeftSidebarVisible ? .all : .detailOnly },
            set: { value in
                let visible = value != .detailOnly
                guard visible != isLeftSidebarVisible else { return }
                settings.isRightSidebarPresented = layout.setLeft(
                    visible,
                    rightPresented: settings.isRightSidebarPresented,
                    userMaximized: inspector.isPanelMaximized
                )
            }
        )
    }

    private func toggleSidebar() {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            leftVisibility.wrappedValue = leftVisibility.wrappedValue == .detailOnly ? .all : .detailOnly
        }
    }

    private func presentInspector(_ presented: Bool) {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            settings.isRightSidebarPresented = presented
        }
    }

    private var detail: some View {
        GeometryReader { geometry in
            let presented = settings.isRightSidebarPresented
            let leftOpen = isLeftSidebarVisible
            let maximized = layout.isPanelMaximized(rightPresented: presented, userMaximized: inspector.isPanelMaximized)
            let treeVisible = layout.embeddedTreeVisible(
                preferred: settings.isEmbeddedTreePresented,
                rightPresented: presented,
                userMaximized: inspector.isPanelMaximized,
                detailWidth: geometry.size.width
            )
            let maxChatWidth = layout.conversationMaxWidth(detailWidth: geometry.size.width, treeVisible: treeVisible)
            let chatWidth = layout.conversationWidth(
                preferred: settings.conversationSplitWidth,
                detailWidth: geometry.size.width,
                treeVisible: treeVisible
            )

            HStack(spacing: 0) {
                if !maximized {
                    conversationColumn(leftOpen: leftOpen)
                        .frame(width: presented ? chatWidth : nil)
                }

                if presented && !maximized {
                    InspectorResizeHandle(
                        axis: .horizontal,
                        value: chatWidth,
                        limits: DS.Size.conversationSplitMinWidth...maxChatWidth,
                        invertDelta: true
                    ) {
                        settings.conversationSplitWidth = $0
                    }
                }

                if presented {
                    RightSidebarView(
                        store: store,
                        chat: current,
                        settings: settings,
                        controller: inspector,
                        layout: layout,
                        detailWidth: geometry.size.width,
                        leftSidebarVisible: leftOpen,
                        isFullScreen: isFullScreen
                    )
                    .frame(minWidth: maximized ? 0 : DS.Size.rightPanelMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .transition(reduced ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private func conversationColumn(leftOpen: Bool) -> some View {
        VStack(spacing: 0) {
            conversationTopBar(leftOpen: leftOpen)
            Divider()
            conversation
        }
        .background(DS.Color.surfaceCanvas)
    }

    private func conversationTopBar(leftOpen: Bool) -> some View {
        let leadingClearance: CGFloat = leftOpen
            ? DS.Space.md
            : (isFullScreen ? DS.Size.fullscreenCollapsedTitleInset : DS.Size.collapsedSidebarTitleInset)
        let newChatShortcut = settings.shortcuts.binding(for: .newUngroupedChat).displayString

        let canOpenSummary = SessionSummaryAvailability.canOpen(for: current)
        let activeProcessCount = sessionSummary.activeProcessCount(for: current.id)
        let summaryShortcut = settings.shortcuts.binding(for: .toggleSessionSummary).displayString
        let summaryHelp: String = {
            guard canOpenSummary else { return "摘要（发送消息后可用）" }
            if activeProcessCount > 0 {
                return "会话摘要  \(summaryShortcut) · \(activeProcessCount) 个活跃后台进程"
            }
            return "会话摘要  \(summaryShortcut)"
        }()

        let presented = settings.isRightSidebarPresented
        let rightTitle = presented ? "隐藏右侧栏" : "显示右侧栏"
        let rightHelp = "\(rightTitle)  \(settings.shortcuts.binding(for: .toggleRightSidebar).displayString)"

        return HStack(spacing: DS.Space.sm) {
            IconButton("square.and.pencil", label: "新聊天（无项目分组）  \(newChatShortcut)") {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                    store.newUngroupedChat()
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(current.title)
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                if let project = current.project, !project.isEmpty {
                    Text(project)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                }
            }
            .allowsHitTesting(false)

            Spacer(minLength: DS.Space.xs)

            if current.syncing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("正在同步会话")
            }

            HStack(spacing: DS.Space.xs) {
                ZStack(alignment: .topTrailing) {
                    IconButton(
                        sessionSummary.isPresented ? "doc.plaintext.fill" : "doc.plaintext",
                        label: summaryHelp,
                        isActive: sessionSummary.isPresented
                    ) {
                        sessionSummary.toggle(
                            for: current,
                            workspacePath: store.resolvedWorkspacePath(for: current)
                        )
                    }
                    .disabled(!canOpenSummary)
                    .accessibilityIdentifier("toggle-session-summary")

                    if canOpenSummary && activeProcessCount > 0 {
                        Circle()
                            .fill(DS.Color.statusSuccess)
                            .frame(width: DS.Size.voiceRecDot, height: DS.Size.voiceRecDot)
                            .offset(x: -DS.Space.xxs, y: DS.Space.xxs)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .popover(
                    isPresented: Binding(
                        get: { sessionSummary.isPresented },
                        set: {
                            sessionSummary.setPresented(
                                $0,
                                chat: current,
                                workspacePath: store.resolvedWorkspacePath(for: current)
                            )
                        }
                    ),
                    arrowEdge: .bottom
                ) {
                    SessionSummaryPopoverView(
                        chat: current,
                        store: store,
                        projectInfo: current.project.flatMap { name in
                            store.workspaceProjects.first { $0.name == name }
                        },
                        controller: sessionSummary,
                        engine: engine,
                        showGitChanges: {
                            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                                inspector.showGitChanges(
                                    from: sessionSummary,
                                    chat: current,
                                    path: store.resolvedWorkspacePath(for: current),
                                    settings: settings
                                )
                            }
                        }
                    )
                }

                IconButton("sidebar.right", label: rightHelp, isActive: presented) {
                    presentInspector(!presented)
                }
                .accessibilityIdentifier("toggle-right-sidebar")
            }
        }
        .padding(.leading, leadingClearance)
        .padding(.trailing, DS.Space.md)
        .frame(height: DS.Size.workbenchTabbarHeight)
        .background {
            ZStack {
                DS.Color.surfaceCanvas
                WindowTitlebarDragArea()
            }
        }
    }

    private var conversation: some View {
        ConversationView(
            chat: current,
            engine: engine,
            catalog: store.agentCatalogs[current.agent],
            projectInfo: current.project.flatMap { name in
                store.workspaceProjects.first { $0.name == name }
            },
            selectAgent: store.selectAgent,
            autoFollowOutput: settings.autoFollowOutput,
            sendShortcut: settings.sendShortcut,
            showScreenshotButton: settings.screenshotShowComposerButton,
            onTriggerScreenshot: onTriggerScreenshot
        )
        .environment(settings)
        .environment(\.openWorkspaceFile, { link in
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                inspector.openWorkspaceLink(link, settings: settings)
            }
        })
        .id(current.id)
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: current.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Color.surfaceCanvas)
        .environment(inspector.navigation)
    }

    @ViewBuilder
    private func dynamicShortcutButton(for action: ShortcutAction, perform: @escaping () -> Void) -> some View {
        let binding = settings.shortcuts.binding(for: action)
        if let equivalent = binding.swiftUIKeyEquivalent {
            Button("", action: perform)
                .keyboardShortcut(equivalent, modifiers: binding.modifiers.swiftUIModifiers)
                .id(binding)
        }
    }
}
