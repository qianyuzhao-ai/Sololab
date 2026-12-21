import SwiftUI

struct Workbench: View {
    @Environment(\.colorScheme) private var scheme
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
                .frame(width: WorkbenchStyle.sidebarWidth).transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if !sidebar { toggle.padding(.leading, 78) }
                    Text(current.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    current.agent.dot
                    Text(current.agent.rawValue).foregroundStyle(.secondary).font(.system(size: 12))
                    Spacer()
                    if current.running { ProgressView().controlSize(.small) }
                    if !sidebar { create }
                    IconButton("flask", "Design Lab  ⇧⌘D") { lab = true }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                }
                .padding(.horizontal, 18).frame(height: 48)
                .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
                ConversationView(chat: current, engine: engine, selectAgent: store.selectAgent)
                .id(current.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WorkbenchStyle.canvas(scheme))
            .clipShape(.rect(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.06), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.07), radius: 4, y: 1)
            .padding(8).padding(.leading, sidebar ? -8 : 0)
        }
        .background(.thinMaterial)
        .background(WorkbenchStyle.shell(scheme))
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 620)
        .background(Button("") { sidebar = true; searchFocus = true }
            .keyboardShortcut("k").opacity(0).accessibilityHidden(true))
        .preferredColorScheme(theme)
        .sheet(isPresented: $lab) { DesignLab() }
    }

    private var toggle: some View {
        IconButton("sidebar.left", "切换侧边栏") {
            withAnimation(reduced ? nil : WorkbenchStyle.sidebarMotion) { sidebar.toggle() }
        }.keyboardShortcut("s", modifiers: [.command, .control])
    }

    private var create: some View {
        IconButton("square.and.pencil", "新建会话  ⌘N") { store.newChat(current.agent) }
            .keyboardShortcut("n")
    }
}
