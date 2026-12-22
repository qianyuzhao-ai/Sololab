import AppKit
import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var theme: ColorScheme?
    let store: WorkbenchStore
    let engine: RustCoreEngineClient
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var lab = false
    @State private var history = false
    private var current: Conversation { store.current }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(
                store: store,
                theme: $theme,
                onOpenDesignLab: { lab = true },
                onOpenHistory: { history = true },
                onOpenSettings: { lab = true }
            )
            .navigationSplitViewColumnWidth(
                min: DS.Size.sidebarMinWidth,
                ideal: DS.Size.sidebarWidth,
                max: DS.Size.sidebarMaxWidth
            )
        } detail: {
            ConversationView(chat: current, engine: engine, selectAgent: store.selectAgent)
                .id(current.id)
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
                                Label("复制 Antigravity 会话 ID", systemImage: "doc.on.doc")
                            }
                            .help("复制会话 ID · " + native.cwd)
                        }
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
        .frame(minWidth: 900, minHeight: 620)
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
        .task(id: current.id) { [current] in
            if !history { await engine.sync(current) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !history { Task { [current] in await engine.sync(current) } }
        }
        .task(id: current.draft) { [current] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            store.persist(current)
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
        .preferredColorScheme(theme)
        .sheet(isPresented: $lab) { DesignLab() }
        .sheet(isPresented: $history) {
            HistoryBrowser(engine: engine)
        }
    }

    private func toggleSidebar() {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }
}
