import SwiftUI

struct SidebarLabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var theme: ColorScheme?
    @State private var preset: SidebarLabPreset = .reference
    @State private var store = SidebarLabPreset.reference.makeStore()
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
                    if preset == .contextMenus {
                        contextMenuShowcaseStage
                    } else {
                        ConversationView(chat: store.current, engine: engine, selectAgent: store.selectAgent)
                            .id(store.current.id)
                    }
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

    private var contextMenuShowcaseStage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("文件夹右键菜单 & 聊天右键菜单实时交互对照")
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Text("在左侧栏任意文件夹或聊天行上直接点击鼠标右键即可弹出原生浮层菜单；也可直接在下方点击八色圆点实时查看左侧文件夹变色")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                HStack(alignment: .top, spacing: DS.Space.xxxl) {
                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        Text("项目文件夹右键菜单（Sololab-Swift）")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                        FolderContextMenuCard(
                            projectName: store.current.project,
                            store: store,
                            onDismiss: {}
                        )
                    }

                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        Text("单条聊天右键菜单（\(store.current.title)）")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                        ChatContextMenuCard(
                            chat: store.current,
                            store: store,
                            onDismiss: {}
                        )
                    }
                }
            }
            .padding(DS.Space.xxxl)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                    FloatingContextMenuPresenter.shared.dismiss()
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
