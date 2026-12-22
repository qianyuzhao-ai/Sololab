import SwiftUI

struct KitchenSinkComponentsSection: View {
    @State private var searchQuery = ""
    @State private var autoFollow = true
    @State private var notifyThreshold = 1
    @State private var removableFiles = ["Workbench.swift", "app/Sources/Features/Block.swift"]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            sectionHeader("6. Components · 7 个可复用基础组件与真实状态矩阵", subtitle: "直接导入真实组件渲染：包含常规变体、禁用对比、最长字数上限（maxLabelChars）及并排对齐校验")

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    componentCell("IconButton · 静默态 / 液态玻璃 / 禁用对比") {
                        GlassEffectContainer(spacing: DS.Space.md) {
                            HStack(spacing: DS.Space.md) {
                                IconButton("sidebar.left", label: "切换侧边栏") {}
                                IconButton("square.and.pencil", label: "新建会话") {}
                                IconButton("folder.badge.plus", label: "添加项目目录", style: .glass) {}
                                IconButton("bell", label: "已禁用通知入口") {}
                                    .disabled(true)
                            }
                        }
                    }

                    verticalHairline

                    componentCell("ActionButton · Primary / Secondary / Destructive") {
                        HStack(spacing: DS.Space.md) {
                            ActionButton("允许一次", variant: .primary) {}
                            ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary) {}
                            ActionButton("拒绝执行", variant: .destructive) {}
                            ActionButton("已提交", variant: .secondary) {}
                                .disabled(true)
                        }
                    }
                }

                horizontalHairline

                HStack(alignment: .top, spacing: 0) {
                    componentCell("AgentBadge · 仅圆点 / 带名称 / 运行呼吸态") {
                        VStack(alignment: .leading, spacing: DS.Space.md) {
                            HStack(spacing: DS.Space.lg) {
                                ForEach(Agent.allCases, id: \.self) { agent in
                                    AgentBadge(agent: agent, showsName: true, isRunning: false)
                                }
                            }
                            HStack(spacing: DS.Space.lg) {
                                AgentBadge(agent: .codex, showsName: false, isRunning: false)
                                AgentBadge(agent: .agy, showsName: true, isRunning: true)
                                Text("← 运行中脉冲 vs 静默圆点")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                            }
                        }
                    }

                    verticalHairline

                    componentCell("ContextPill · 只读分支 / 可移除文件 / 32 字上限") {
                        VStack(alignment: .leading, spacing: DS.Space.md) {
                            HStack(spacing: DS.Space.sm) {
                                ContextPill("main", systemImage: "arrow.triangle.branch")
                                ForEach(removableFiles, id: \.self) { file in
                                    ContextPill(file, systemImage: "doc.text") {
                                        removableFiles.removeAll { $0 == file }
                                    }
                                }
                            }
                            if removableFiles.count < 2 {
                                ActionButton("恢复示例文件胶囊", variant: .secondary) {
                                    removableFiles = ["Workbench.swift", "app/Sources/Features/Block.swift"]
                                }
                            }
                        }
                    }
                }

                horizontalHairline

                HStack(alignment: .top, spacing: 0) {
                    componentCell("SearchField(.glass) + ActionButton(.regular) · 32pt 并排对齐校验") {
                        GlassEffectContainer(spacing: DS.Space.md) {
                            HStack(spacing: DS.Space.md) {
                                SearchField("搜索项目文件或会话", text: $searchQuery, shortcut: "⌘K", style: .glass)
                                ActionButton("新建会话", systemImage: "plus", variant: .secondary, size: .regular) {}
                            }
                        }
                    }

                    verticalHairline

                    componentCell("SettingRow · Toggle / Picker / 禁用态与多行副标") {
                        VStack(spacing: 0) {
                            SettingRow("流式输出自动跟随", subtitle: "Agent 连续输出新段落时保持滚动锚定在底部，手动上滚后自动暂停") {
                                Toggle("", isOn: $autoFollow).labelsHidden()
                            }
                            horizontalHairline
                            SettingRow("后台完成提醒阈值", subtitle: "仅在任务耗时超过设定秒数后推送通知") {
                                Picker("", selection: $notifyThreshold) {
                                    Text("立即").tag(0)
                                    Text("超过 10 秒").tag(1)
                                    Text("超过 30 秒").tag(2)
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                            .disabled(!autoFollow)
                        }
                    }
                }

                horizontalHairline

                HStack(alignment: .top, spacing: 0) {
                    componentCell("SidebarRow · 文件树紧凑行（中间截断 + Diff 角标）") {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            SidebarRow("Sources", systemImage: "folder", selected: false, density: .compact) {}
                            SidebarRow(
                                "DesignTokens.generated.swift",
                                systemImage: "swift",
                                selected: true,
                                density: .compact,
                                indentation: 1,
                                badge: "+42 −8"
                            ) {}
                            SidebarRow(
                                "ArchivedConversationHistory.swift",
                                systemImage: "doc.text",
                                selected: false,
                                density: .compact,
                                indentation: 1,
                                badge: "只读"
                            ) {}
                            .disabled(true)
                        }
                        .frame(maxWidth: DS.Size.sidebarWidth)
                    }

                    verticalHairline

                    componentCell("SidebarRow · 对话会话行（选中 / 待审批 / 未读）") {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            SidebarRow(
                                "优化流式消息渲染与局部重排",
                                selected: true,
                                action: {},
                                leading: { AgentBadge(agent: .codex, isRunning: false) }
                            )
                            SidebarRow(
                                "检查启动流程并运行单元测试",
                                selected: false,
                                emphasized: true,
                                action: {},
                                leading: { AgentBadge(agent: .agy, isRunning: false) },
                                trailing: {
                                    Image(systemName: "hand.raised.fill")
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(DS.Color.statusWarning)
                                }
                            )
                            SidebarRow(
                                "整理系统通知与未读红点状态",
                                selected: false,
                                emphasized: true,
                                action: {},
                                leading: { AgentBadge(agent: .grok, isRunning: false) },
                                trailing: {
                                    Circle()
                                        .fill(DS.Color.accent)
                                        .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                                }
                            )
                        }
                        .frame(maxWidth: DS.Size.sidebarWidth)
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
        }
    }

    private var horizontalHairline: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(width: 0.5)
    }

    private func componentCell<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            Text(title)
                .font(DS.Typography.code)
                .foregroundStyle(DS.Color.contentSecondary)
            content()
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
