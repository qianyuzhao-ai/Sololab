import SwiftUI

struct Workbench: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var theme: ColorScheme?
    let store: WorkbenchStore
    let engine: any CoreEngineClient
    @State private var sidebar = true
    @State private var lab = false
    private var current: Conversation { store.current }

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                Sidebar(
                    store: store,
                    theme: $theme,
                    onToggleSidebar: toggleSidebar,
                    onOpenSettings: { lab = true }
                )
                .frame(width: DS.Size.sidebarWidth)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            VStack(spacing: 0) {
                HStack(spacing: DS.Space.md) {
                    if !sidebar {
                        HStack(spacing: DS.Space.xs) {
                            IconButton("sidebar.leading", label: "展开侧边栏  ⌃⌘S", action: toggleSidebar)
                            IconButton("square.and.pencil", label: "新聊天  ⌘N") {
                                store.newChat(current.agent)
                            }
                        }
                        .padding(.leading, DS.Size.trafficLightInset)
                    }

                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "folder")
                            .font(DS.Typography.controlMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                        Text(current.project)
                            .font(DS.Typography.controlMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }

                    Text("/")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentTertiary)

                    Text(current.title)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)

                    Spacer()

                    AgentBadge(
                        agent: current.agent,
                        model: current.model,
                        showsName: true,
                        isRunning: current.running
                    )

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
            Group {
                Button("") { toggleSidebar() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button("") { store.newChat(current.agent) }
                    .keyboardShortcut("n")
            }
            .opacity(0)
            .accessibilityHidden(true)
        )
        .preferredColorScheme(theme)
        .sheet(isPresented: $lab) { DesignLab() }
    }

    private func toggleSidebar() {
        withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
            sidebar.toggle()
        }
    }
}
