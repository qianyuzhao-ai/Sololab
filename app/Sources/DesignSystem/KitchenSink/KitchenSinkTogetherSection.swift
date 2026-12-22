import SwiftUI

struct KitchenSinkTogetherSection: View {
    @State private var sidebarQuery = ""
    @State private var selectedFile: String? = "ConversationView.swift"
    @State private var previewChats = Samples.chats()
    @State private var previewEngine = PreviewMockEngine()
    @State private var activeChatIndex = 0

    private let projectFiles: [(name: String, icon: String, changed: String?)] = [
        ("DESIGN.md", "doc.richtext", nil),
        ("DesignTokens.generated.swift", "swift", nil),
        ("ConversationView.swift", "swift", "+18 −6"),
        ("Composer.swift", "swift", "+12 −4")
    ]

    private var activeChat: Conversation {
        previewChats[activeChatIndex]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            sectionHeader(
                "7. Together · 核心目标界面联调（项目文件 + 对话 Sidebar + 中央 Agent 对话流）",
                subtitle: "仅使用上方 Token 与基础组件组装目标主界面，检验所有零件同屏并置时的层次与对比"
            )

            HStack(spacing: 0) {
                // Left Sidebar: Search + Project Files + Conversations
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: DS.Space.xs) {
                        Text("Sololab-Swift")
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                        Text("main")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                        Spacer()
                        IconButton("square.and.pencil", label: "新建会话") {}
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .frame(height: DS.Size.barTop)

                    VStack(spacing: 0) {
                        SearchField("搜索项目文件或会话", text: $sidebarQuery, shortcut: "⌘K")
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.bottom, DS.Space.md)

                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            groupHeader("项目文件")
                            ForEach(projectFiles, id: \.name) { file in
                                SidebarRow(
                                    file.name,
                                    systemImage: file.icon,
                                    selected: selectedFile == file.name,
                                    density: .compact,
                                    badge: file.changed
                                ) {
                                    selectedFile = file.name
                                }
                            }

                            groupHeader("对话会话")
                            ForEach(Array(previewChats.prefix(3).enumerated()), id: \.element.id) { idx, chat in
                                SidebarRow(
                                    chat.title,
                                    selected: idx == activeChatIndex,
                                    action: { activeChatIndex = idx },
                                    leading: {
                                        AgentBadge(agent: chat.agent, isRunning: chat.running)
                                    },
                                    trailing: {
                                        HStack(spacing: DS.Space.xs) {
                                            if chat.waiting {
                                                Image(systemName: "hand.raised.fill")
                                                    .font(DS.Typography.caption)
                                                    .foregroundStyle(DS.Color.statusWarning)
                                            }
                                            if chat.running {
                                                ProgressView().controlSize(.mini)
                                            }
                                        }
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, DS.Space.md)
                    }
                }
                .frame(width: DS.Size.sidebarWidth)

                // Center Framed Conversation Canvas
                VStack(spacing: 0) {
                    HStack(spacing: DS.Space.md) {
                        Text(activeChat.title)
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .lineLimit(1)
                        AgentBadge(agent: activeChat.agent, showsName: true, isRunning: activeChat.running)
                        if let selectedFile {
                            ContextPill(selectedFile, systemImage: "doc.text")
                        }
                        Spacer()
                        IconButton("sidebar.right", label: "切换文件详情") {}
                    }
                    .padding(.horizontal, DS.Space.xl)
                    .frame(height: DS.Size.barTop)

                    ConversationView(chat: activeChat, engine: previewEngine) { agent in
                        if let idx = previewChats.firstIndex(where: { $0.agent == agent }) {
                            activeChatIndex = idx
                        }
                    }
                    .id(activeChat.id)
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

    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(DS.Typography.captionMedium)
            .foregroundStyle(DS.Color.contentSecondary)
            .padding(.horizontal, DS.Space.md)
            .padding(.top, DS.Space.lg)
            .padding(.bottom, DS.Space.xs)
    }
}
