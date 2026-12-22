import SwiftUI

struct SidebarLabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var theme: ColorScheme?
    @State private var preset: SidebarLabPreset = .mixedPinned
    @State private var store = SidebarLabPreset.mixedPinned.makeStore()
    @State private var engine = PreviewMockEngine()
    @State private var widthOption = 1
    @State private var sidebarVisible = true

    private var sidebarWidth: CGFloat {
        switch widthOption {
        case 0: 224
        case 2: 276
        default: DS.Size.sidebarWidth
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controlToolbar

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            HStack(spacing: 0) {
                if sidebarVisible {
                    Sidebar(
                        store: store,
                        theme: $theme,
                        showsTrafficLightInset: false,
                        onToggleSidebar: {
                            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                                sidebarVisible = false
                            }
                        }
                    )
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
                Text("场景")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Picker("场景", selection: $preset) {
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
                    Text("224pt").tag(0)
                    Text("240pt 标准").tag(1)
                    Text("276pt").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            Spacer()

            ActionButton("全部收起", variant: .secondary) {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.expandedProjects.removeAll()
                }
            }

            ActionButton("展开示例组", variant: .secondary) {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    store.expandedProjects = Set(store.projects.prefix(3))
                }
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.md)
        .background(DS.Color.surfaceCanvas)
    }

    private var canvasTopBar: some View {
        HStack(spacing: DS.Space.md) {
            if !sidebarVisible {
                IconButton("sidebar.leading", label: "展开侧边栏") {
                    withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                        sidebarVisible = true
                    }
                }
            }

            HStack(spacing: DS.Space.sm) {
                Image(systemName: "folder")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Text(store.current.project)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            Text("/")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentTertiary)

            Text(store.current.title)
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)

            Spacer()

            AgentBadge(
                agent: store.current.agent,
                model: store.current.model,
                showsName: true,
                isRunning: store.current.running
            )
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: DS.Size.barTop)
    }
}
