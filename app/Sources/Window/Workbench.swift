import AppKit
import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.openSettings) private var openSettings
    let store: WorkbenchStore
    let engine: RustCoreEngineClient
    let settings: AppSettings
    let notifications: NotificationCoordinator
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var lab = false
    @State private var draftSave: Task<Void, Never>?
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
        .frame(minWidth: 900, minHeight: 620)
        .preferredColorScheme(settings.colorScheme)
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: store.launchStatus)
        .task {
            await notifications.prepare()
            await engine.start(autoSync: settings.autoRefreshHistory)
        }
    }

    private var workspace: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(
                store: store,
                theme: themeBinding,
                onOpenSettings: { openSettings() }
            )
            .navigationSplitViewColumnWidth(
                min: DS.Size.sidebarMinWidth,
                ideal: DS.Size.sidebarWidth,
                max: DS.Size.sidebarMaxWidth
            )
        } detail: {
            ConversationView(
                chat: current,
                engine: engine,
                catalog: store.agentCatalogs[current.agent],
                projectInfo: current.project.flatMap { name in
                    store.workspaceProjects.first { $0.name == name }
                },
                selectAgent: store.selectAgent,
                autoFollowOutput: settings.autoFollowOutput,
                sendShortcut: settings.sendShortcut
            )
                .environment(settings)
                .id(current.id)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: current.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.Color.surfaceCanvas)
                .navigationTitle(current.title)
                .navigationSubtitle(current.project ?? "")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                                store.newUngroupedChat()
                            }
                        } label: {
                            Label("新聊天（无项目分组）", systemImage: "square.and.pencil")
                        }
                        .help("新聊天（无项目分组）  ⌘N")
                    }

                    if current.syncing {
                        ToolbarItem(placement: .automatic) {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel("正在同步会话")
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }

                    if let native = current.native {
                        ToolbarItem(placement: .automatic) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(native.sessionId, forType: .string)
                            } label: {
                                Label("复制 \(current.agent.rawValue) 会话 ID", systemImage: "doc.on.doc")
                            }
                            .help("复制会话 ID · " + native.cwd)
                        }
                    }

                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            lab = true
                        } label: {
                            Label("规范总览", systemImage: "flask")
                        }
                        .help("规范总览  ⇧⌘D")
                    }

                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            // 右侧栏占位，后续接入右侧栏展开/收起
                        } label: {
                            Label("切换右侧栏", systemImage: "sidebar.right")
                        }
                        .help("右侧栏")
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .background(
            Group {
                Button("") { toggleSidebar() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button("") { store.newUngroupedChat() }
                    .keyboardShortcut("n")
                Button("") { lab = true }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            .opacity(0)
            .accessibilityHidden(true)
        )
        .onChange(of: current.id) {
            notifications.handleChatSelected(current)
            Task { [current] in await engine.sync(current, checkAccess: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            notifications.handleWorkbenchBecameActive()
            if settings.autoRefreshHistory && store.launchStatus == nil {
                Task { await engine.synchronizeRecent() }
            }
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

    private func toggleSidebar() {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }
}
