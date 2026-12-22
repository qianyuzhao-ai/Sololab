import SwiftUI

struct KitchenSinkTogetherSection: View {
    @State private var store = SidebarLabPreset.normal.makeStore()
    @State private var previewEngine = PreviewMockEngine()
    @State private var theme: ColorScheme?
    @FocusState private var searchFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            sectionHeader(
                "7. Together · 核心目标界面联调（多项目分段 Sidebar + 中央 Agent 对话流）",
                subtitle: "直接组合真实 Sidebar 与 ConversationView，检验多项目会话/文件切换与主画布并置时的视觉平衡"
            )

            HStack(spacing: 0) {
                Sidebar(
                    store: store,
                    theme: $theme,
                    searchFocus: $searchFocus,
                    showsTrafficLightInset: false
                ) {
                    IconButton("square.and.pencil", label: "新建会话") {
                        store.newChat(store.current.agent)
                    }
                }
                .frame(width: DS.Size.sidebarWidth)

                VStack(spacing: 0) {
                    HStack(spacing: DS.Space.md) {
                        Text(store.current.title)
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .lineLimit(1)
                        AgentBadge(agent: store.current.agent, showsName: true, isRunning: store.current.running)
                        if let selectedFile = store.selectedFileID {
                            let shortName = selectedFile.split(separator: "/").last.map(String.init) ?? selectedFile
                            ContextPill(shortName, systemImage: "doc.text")
                        }
                        Spacer()
                        IconButton("sidebar.right", label: "切换详情") {}
                    }
                    .padding(.horizontal, DS.Space.xl)
                    .frame(height: DS.Size.barTop)

                    ConversationView(chat: store.current, engine: previewEngine, selectAgent: store.selectAgent)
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
