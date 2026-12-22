import AppKit
import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var theme: ColorScheme?
    let store: WorkbenchStore
    let engine: RustCoreEngineClient
    @State private var isFullScreen = false
    @State private var sidebar = true
    @State private var sidebarWidth: CGFloat = DS.Size.sidebarWidth
    @State private var dragStartWidth: CGFloat?
    @State private var lab = false
    @State private var history = false
    private var current: Conversation { store.current }

    private var toolbarInset: CGFloat {
        isFullScreen ? DS.Space.xl : DS.Size.trafficLightInset + DS.Space.md
    }

    private var compactToolbarWidth: CGFloat {
        toolbarInset + DS.Size.controlSm * 2 + DS.Space.xs + DS.Space.md
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                Sidebar(
                    store: store,
                    theme: $theme,
                    onOpenDesignLab: { lab = true },
                    onOpenHistory: { history = true },
                    onOpenSettings: { lab = true }
                )
                .frame(width: sidebarWidth)
                .transition(.move(edge: .leading).combined(with: .opacity))

                SidebarResizeHandle(
                    width: $sidebarWidth,
                    dragStartWidth: $dragStartWidth
                )
            }

            VStack(spacing: 0) {
                HStack(spacing: DS.Space.md) {
                    if let projectName = current.project {
                        HStack(spacing: DS.Space.sm) {
                            Image(systemName: "folder")
                                .font(DS.Typography.controlMedium)
                                .foregroundStyle(DS.Color.contentSecondary)
                            Text(projectName)
                                .font(DS.Typography.controlMedium)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }

                        Text("/")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentTertiary)
                    }

                    Text(current.title)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)

                    Spacer()

                    if current.syncing {
                        ProgressView().controlSize(.small).accessibilityLabel("正在同步会话")
                    }
                    if let native = current.native {
                        IconButton("doc.on.doc", label: "复制 Antigravity 会话 ID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(native.sessionId, forType: .string)
                        }
                        .help("复制会话 ID · " + native.cwd)
                    }
                    AgentBadge(
                        agent: current.agent,
                        model: current.model,
                        showsName: true,
                        isRunning: current.running
                    )
                }
                .padding(.leading, sidebar ? DS.Space.xl : compactToolbarWidth - DS.Space.md)
                .padding(.trailing, DS.Space.xl)
                .frame(height: DS.Size.barTop - DS.Space.md)
                .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))

                ConversationView(chat: current, engine: engine, selectAgent: store.selectAgent)
                    .id(current.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.Color.surfaceCanvas)
            .clipShape(.rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
            .dsShadow(DS.Shadow.canvas)
            .padding(.vertical, DS.Space.md)
            .padding(.trailing, DS.Space.md)
            .padding(.leading, sidebar ? 0 : DS.Space.md)
        }
        .overlay(alignment: .topLeading) {
            SidebarToolbar(store: store, onToggleSidebar: toggleSidebar)
                .padding(.leading, toolbarInset)
                .frame(width: sidebar ? sidebarWidth : compactToolbarWidth)
                .padding(.top, DS.Space.md)
        }
        .background(.thinMaterial)
        .background(DS.Color.surfaceShell)
        .ignoresSafeArea()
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
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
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
        .sheet(isPresented: $history) { HistoryBrowser(engine: engine) }
        .sheet(isPresented: $lab) { DesignLab() }
    }

    private func toggleSidebar() {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            sidebar.toggle()
        }
    }
}

private struct SidebarResizeHandle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var width: CGFloat
    @Binding var dragStartWidth: CGFloat?
    @State private var hovered = false

    private var isActive: Bool {
        hovered || dragStartWidth != nil
    }

    var body: some View {
        ZStack {
            ResizeCursorView()
            Capsule()
                .fill(isActive ? DS.Color.borderSubtle : Color.clear)
                .frame(width: DS.Space.xxs)
                .padding(.vertical, DS.Space.xxl)
        }
        .frame(width: DS.Size.resizeHandleWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStartWidth ?? width
                    if dragStartWidth == nil {
                        dragStartWidth = start
                    }
                    let proposed = start + value.translation.width
                    width = min(DS.Size.sidebarMaxWidth, max(DS.Size.sidebarMinWidth, proposed))
                }
                .onEnded { _ in
                    dragStartWidth = nil
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                width = DS.Size.sidebarWidth
            }
        }
        .accessibilityLabel("拖拽调整侧边栏宽度")
    }
}

private struct ResizeCursorView: NSViewRepresentable {
    final class CursorNSView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }
    }

    func makeNSView(context: Context) -> CursorNSView {
        CursorNSView()
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}
