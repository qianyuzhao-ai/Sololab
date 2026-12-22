import SwiftUI

struct KitchenSinkTogetherSection: View {
    @State private var store = WorkbenchStore(chats: [])
    @State private var theme: ColorScheme?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            sectionHeader(
                "7. Together · macOS 27 Liquid Glass 工作台联调（悬浮玻璃侧栏 + 顶栏胶囊 + 主对话画布）",
                subtitle: "检验悬浮侧栏分组、顶栏玻璃胶囊与全铺主画布的层次关系。设计预览不会调用 CLI。"
            )

            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    GlassEffectContainer(spacing: DS.Space.md) {
                        HStack(spacing: DS.Space.md) {
                            HStack(spacing: DS.Space.xs) {
                                IconButton("sidebar.leading", label: "切换侧边栏") {}
                                IconButton("square.and.pencil", label: "新建会话") {}
                            }
                            .padding(.horizontal, DS.Space.xs)
                            .frame(height: DS.Size.controlMd)
                            .dsGlass(DS.Glass.floating)

                            Spacer()

                            HStack(spacing: DS.Space.md) {
                                if let projectName = store.current.project {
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
                                Text(store.current.title)
                                    .font(DS.Typography.controlSemibold)
                                    .foregroundStyle(DS.Color.contentPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, DS.Space.lg)
                            .frame(height: DS.Size.controlMd)
                            .dsGlass(DS.Glass.floating)

                            Spacer()

                            HStack(spacing: 0) {
                                AgentBadge(
                                    agent: store.current.agent,
                                    model: store.current.model,
                                    showsName: true,
                                    isRunning: store.current.running
                                )
                            }
                            .padding(.horizontal, DS.Space.lg)
                            .frame(height: DS.Size.controlMd)
                            .dsGlass(DS.Glass.floating)
                        }
                    }
                    .padding(.leading, DS.Size.sidebarWidth + DS.Space.xl)
                    .padding(.trailing, DS.Space.xl)
                    .padding(.top, DS.Space.md)

                    ContentUnavailableView("设计预览", systemImage: "text.bubble", description: Text("请在主窗口使用 Antigravity CLI。"))
                        .id(store.current.id)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.Color.surfaceCanvas)

                Sidebar(store: store, theme: $theme)
                    .frame(width: DS.Size.sidebarWidth)
                    .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                    .padding(DS.Space.md)
            }
            .frame(height: 620)
            .clipShape(.rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
        }
    }
}
