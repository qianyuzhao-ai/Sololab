import SwiftUI

struct SidebarLabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var theme: ColorScheme?
    @State private var preset: SidebarLabPreset = .normal
    @State private var store = SidebarLabPreset.normal.makeStore()
    @State private var engine = PreviewMockEngine()
    @State private var widthOption = 1
    @State private var sidebarVisible = true
    @FocusState private var searchFocus: Bool

    private var sidebarWidth: CGFloat {
        switch widthOption {
        case 0: 216
        case 2: 280
        default: DS.Size.sidebarWidth
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controlToolbar

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            // Realistic Window Shell + Sidebar + Framed Canvas Stage
            HStack(spacing: 0) {
                if sidebarVisible {
                    Sidebar(
                        store: store,
                        theme: $theme,
                        searchFocus: $searchFocus,
                        showsTrafficLightInset: false
                    ) {
                        IconButton("sidebar.left", label: "收起侧边栏") {
                            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                                sidebarVisible = false
                            }
                        }
                        IconButton("square.and.pencil", label: "在当前项目新建会话") {
                            store.newChat(store.current.agent)
                        }
                    }
                    .frame(width: sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }

                VStack(spacing: 0) {
                    canvasTopBar
                    ConversationView(chat: store.current, engine: engine, selectAgent: store.selectAgent)
                        .id(store.current.id)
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
                .padding(.leading, sidebarVisible ? 0 : DS.Space.md)
            }
            .background(.thinMaterial)
            .background(DS.Color.surfaceShell)
        }
    }

    private var controlToolbar: some View {
        HStack(spacing: DS.Space.lg) {
            HStack(spacing: DS.Space.sm) {
                Text("数据场景")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Picker("数据场景", selection: $preset) {
                    ForEach(SidebarLabPreset.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: preset) { _, next in
                    engine.stop(store.current)
                    store = next.makeStore()
                }
            }

            HStack(spacing: DS.Space.sm) {
                Text("栏宽")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Picker("栏宽", selection: $widthOption) {
                    Text("216pt").tag(0)
                    Text("240pt 标准").tag(1)
                    Text("280pt").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            Spacer()

            ActionButton(
                store.current.running ? "停止运行态" : "模拟运行态",
                systemImage: store.current.running ? "stop.fill" : "bolt.fill",
                variant: .secondary
            ) {
                store.current.running.toggle()
            }

            ActionButton("模拟无匹配搜索", variant: .secondary) {
                store.query = "nonexistent_symbol_404"
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.md)
        .background(DS.Color.surfaceCanvas)
    }

    private var canvasTopBar: some View {
        HStack(spacing: DS.Space.md) {
            if !sidebarVisible {
                IconButton("sidebar.left", label: "展开侧边栏") {
                    withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                        sidebarVisible = true
                    }
                }
            }
            Text(store.current.title)
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
            AgentBadge(agent: store.current.agent, showsName: true, isRunning: store.current.running)
            if let selectedFileID = store.selectedFileID {
                let shortName = selectedFileID.split(separator: "/").last.map(String.init) ?? selectedFileID
                ContextPill(shortName, systemImage: "doc.text") {
                    store.selectedFileID = nil
                }
            }
            Spacer()
            Text("\(store.current.project)")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: DS.Size.barTop)
    }
}
