import SwiftUI

struct KitchenSinkTogetherSection: View {
    @State private var store = WorkbenchStore(chats: [])
    @State private var theme: ColorScheme?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            sectionHeader(
                "7. Together · 核心工作台联调（着色文件夹分组 Sidebar + 中央 Agent 对话流）",
                subtitle: "检验侧栏分组、空文件夹提示与主画布的整体层次。设计预览不会调用 CLI。"
            )

            HStack(spacing: 0) {
                Sidebar(store: store, theme: $theme)
                    .frame(width: DS.Size.sidebarWidth)
                    .overlay(alignment: .top) {
                        SidebarToolbar(store: store, onToggleSidebar: {})
                            .padding([.top, .leading], DS.Space.md)
                    }

                VStack(spacing: 0) {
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

                    ContentUnavailableView("设计预览", systemImage: "text.bubble", description: Text("请在主窗口使用 Antigravity CLI。"))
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
            }
            .frame(height: 620)
            .background(DS.Color.surfaceShell, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
        }
    }
}
