import SwiftUI

struct KitchenSinkComponentsSection: View {
    @State private var searchQuery = ""
    @State private var autoFollow = true
    @State private var notifyThreshold = 1
    @State private var removableFiles = ["Workbench.swift", "app/Sources/Features/Block.swift"]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            sectionHeader("6. Components · 6 个可复用基础组件与真实状态矩阵", subtitle: "直接导入真实组件渲染：包含常规变体、禁用对比、最长字数上限（maxLabelChars）及并排对齐校验")

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    componentCell("IconButton · 静默态 / 禁用对比") {
                        HStack(spacing: DS.Space.md) {
                            IconButton("sidebar.left", label: "切换侧边栏") {}
                            IconButton("square.and.pencil", label: "新建会话") {}
                            IconButton("doc.on.doc", label: "复制代码") {}
                            IconButton("bell", label: "已禁用通知入口") {}
                                .disabled(true)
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
                    componentCell("SearchField + ActionButton(.regular) · 32pt 并排对齐校验") {
                        HStack(spacing: DS.Space.md) {
                            SearchField("搜索项目文件或会话", text: $searchQuery, shortcut: "⌘K")
                            ActionButton("新建会话", systemImage: "plus", variant: .secondary, size: .regular) {}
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
