import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var theme: ColorScheme?
    let store: WorkbenchStore
    let engine: any CoreEngineClient
    @State private var sidebar = true
    @State private var lab = false
    @FocusState private var searchFocus: Bool
    private var current: Conversation { store.current }

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                Sidebar(store: store, theme: $theme, searchFocus: $searchFocus) {
                    toggle
                    create
                }
                .frame(width: DS.Size.sidebarWidth)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                HStack(spacing: DS.Space.md) {
                    if !sidebar {
                        HStack(spacing: 0) { toggle }
                            .padding(.leading, DS.Size.trafficLightInset)
                    }
                    Text(current.title)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                    AgentBadge(agent: current.agent, showsName: true, isRunning: current.running)
                    Spacer()
                    if current.running {
                        ProgressView().controlSize(.small)
                    }
                    if !sidebar { create }
                    IconButton("flask", label: "Design Lab  ⇧⌘D") { lab = true }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                }
                .padding(.horizontal, DS.Space.xl)
                .frame(height: DS.Size.barTop)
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
        .background(.thinMaterial)
        .background(DS.Color.surfaceShell)
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 620)
        .background(
            Button("") { sidebar = true; searchFocus = true }
                .keyboardShortcut("k")
                .opacity(0)
                .accessibilityHidden(true)
        )
        .preferredColorScheme(theme)
        .sheet(isPresented: $lab) { DesignLab() }
    }

    private var toggle: some View {
        IconButton("sidebar.left", label: "切换侧边栏") {
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                sidebar.toggle()
            }
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
    }

    private var create: some View {
        IconButton("square.and.pencil", label: "新建会话  ⌘N") {
            store.newChat(current.agent)
        }
        .keyboardShortcut("n")
    }
}
