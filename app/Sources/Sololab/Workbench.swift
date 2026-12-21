import SwiftUI

@main struct SololabApp: App {
    var body: some Scene {
        Window("Sololab", id: "workbench") { Workbench() }
            .defaultSize(width: 1180, height: 800)
            .windowStyle(.hiddenTitleBar)
            .windowToolbarStyle(.unifiedCompact)
    }
}

extension Agent {
    var tint: Color {
        switch self {
        case .codex: Color(red: 0.16, green: 0.55, blue: 0.47)
        case .agy: Color(red: 0.83, green: 0.44, blue: 0.28)
        case .grok: .blue
        case .pi: .indigo
        }
    }

    var dot: some View { Circle().fill(tint).frame(width: 7, height: 7) }
}

struct IconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(label).accessibilityLabel(label)
    }
}

struct Workbench: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var theme: ColorScheme?
    @State private var chats = Samples.chats()
    @State private var selected = 0
    @State private var sidebar = true
    @State private var query = ""
    @State private var lab = false
    @FocusState private var searchFocus: Bool
    @State private var engine = PreviewMockEngine()
    private var current: Conversation { chats[selected] }

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                navigation.frame(width: 242).transition(.move(edge: .leading).combined(with: .opacity))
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
                ConversationView(chat: current, engine: engine) { agent in
                    if current.blocks.isEmpty { current.agent = agent }
                    else { newChat(agent) }
                }
                .id(current.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(scheme == .dark ? Color(white: 0.098) : Color(red: 0.991, green: 0.988, blue: 0.98))
            .clipShape(.rect(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.06), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.07), radius: 4, y: 1)
            .padding(8).padding(.leading, sidebar ? -8 : 0)
        }
        .background(.thinMaterial)
        .background(scheme == .dark ? Color(white: 0.08) : Color(red: 0.92, green: 0.915, blue: 0.9))
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 620)
        .background(Button("") { sidebar = true; searchFocus = true }
            .keyboardShortcut("k").opacity(0).accessibilityHidden(true))
        .preferredColorScheme(theme)
        .sheet(isPresented: $lab) { DesignLab() }
    }

    private var toggle: some View {
        IconButton("sidebar.left", "切换侧边栏") {
            withAnimation(reduced ? nil : .spring(response: 0.34, dampingFraction: 0.94)) { sidebar.toggle() }
        }.keyboardShortcut("s", modifiers: [.command, .control])
    }

    private var create: some View {
        IconButton("square.and.pencil", "新建会话  ⌘N") { newChat(current.agent) }
            .keyboardShortcut("n")
    }

    private func newChat(_ agent: Agent) {
        let project = current.project
        selected = chats.firstIndex { $0.project == project } ?? 0
        chats.insert(Conversation("新会话", agent, project: project), at: selected)
        query = ""
    }

    private var navigation: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) { Spacer(); toggle; create }
                .padding(.trailing, 11).frame(height: 58).background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                TextField("搜索会话", text: $query).textFieldStyle(.plain).focused($searchFocus)
                    .onSubmit {
                        if let first = chats.firstIndex(where: matches) {
                            selected = first; query = ""; searchFocus = false
                        }
                    }
                if query.isEmpty { Text("⌘K").font(.caption) }
                else { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
            }
            .foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 33)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 9)).padding(.horizontal, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(["Sololab", "Orbit"], id: \.self) { project in
                        let indices = chats.indices.filter { chats[$0].project == project && matches(chats[$0]) }
                        if !indices.isEmpty {
                            HStack(spacing: 7) {
                                Image(systemName: "folder")
                                Text(project).fontWeight(.semibold)
                                Spacer()
                                Image(systemName: "arrow.triangle.branch")
                                Text("main")
                            }
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, 24).padding(.bottom, 6)
                            ForEach(indices, id: \.self) { i in
                                ChatRow(chat: chats[i], selected: selected == i) {
                                    selected = i; searchFocus = false
                                }
                            }
                        }
                    }
                    if !chats.contains(where: matches) { Text("没有匹配的会话").foregroundStyle(.secondary).padding() }
                }.padding(.horizontal, 10)
            }
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.up.fill")
                Text("Sololab").fontWeight(.semibold)
                Text("Mock").font(.caption).foregroundStyle(.secondary)
                Spacer()
                IconButton(scheme == .dark ? "sun.max" : "moon", "切换外观") {
                    theme = scheme == .dark ? .light : .dark
                }
            }.padding(15)
        }
    }

    private func matches(_ chat: Conversation) -> Bool {
        query.isEmpty || [chat.title, chat.agent.rawValue, chat.project].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

private struct ChatRow: View {
    let chat: Conversation
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                chat.agent.dot
                Text(chat.title).lineLimit(1)
                Spacer()
                if chat.waiting { Image(systemName: "hand.raised").foregroundStyle(.orange).help("等待选择") }
                if chat.running { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(.primary.opacity(selected ? 0.085 : hovered ? 0.04 : 0), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }.help(chat.agent.rawValue)
    }
}
