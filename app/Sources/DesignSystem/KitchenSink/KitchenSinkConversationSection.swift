import SololabCore
import SwiftUI

struct KitchenSinkConversationSection: View {
    @State private var scenario = 0
    @State private var lastDecisionFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.lg) {
                sectionHeader(
                    "8. Conversation Stream · 消息对话流全状态预览（720pt 阅读中轴 + 过程自动收束）",
                    subtitle: "纯本地视图状态预演，不启动任何 CLI 进程。点击过程摘要行或工具行可检验展开/收起与单栏 Diff。"
                )

                Spacer()

                Picker("对话流场景", selection: $scenario) {
                    Text("完成后自动收束").tag(0)
                    Text("流式生成中").tag(1)
                    Text("权限与扩展问答").tag(2)
                    Text("异常保留与空舞台").tag(3)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: DS.Space.xxl) {
                switch scenario {
                case 0:
                    completedAutoCollapsedPreview
                case 1:
                    liveStreamingPreview
                case 2:
                    permissionAndQuestionPreview
                default:
                    failureAndEmptyStagePreview
                }
            }
            .padding(.vertical, DS.Space.xxl)
            .padding(.horizontal, DS.Space.xxxl)
            .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
        }
    }

    private var completedAutoCollapsedPreview: some View {
        let turns = TurnGrouping.build(blocks: Self.sampleCompletedBlocks, isSessionRunning: false)
        return VStack(alignment: .leading, spacing: DS.Space.xxl) {
            ForEach(turns) { turn in
                ConversationTurnView(
                    turn: turn,
                    agent: .codex,
                    workspaceName: "Sololab-Swift",
                    answer: { _ in }
                )
            }
        }
    }

    private var liveStreamingPreview: some View {
        let turns = TurnGrouping.build(blocks: Self.sampleStreamingBlocks, isSessionRunning: true)
        return VStack(alignment: .leading, spacing: DS.Space.xxl) {
            ForEach(turns) { turn in
                ConversationTurnView(
                    turn: turn,
                    agent: .agy,
                    workspaceName: "Sololab-Swift",
                    answer: { _ in }
                )
            }

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Text("首帧到达前的安静等待态（TurnWaitingRow）")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                TurnWaitingRow(agent: .agy)
            }
        }
    }

    private var permissionAndQuestionPreview: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            if let feedback = lastDecisionFeedback {
                SessionStatusBanner(
                    icon: "checkmark.circle",
                    message: "预览回调已触发：\(feedback)"
                )
            }

            PermissionCardView(
                decision: PendingDecision(
                    token: 101,
                    category: .permission,
                    title: "写入 app/Sources/Features/FocusSession/ConversationView.swift",
                    toolKind: .edit,
                    diffs: [
                        FileDiff(
                            path: "app/Sources/Features/FocusSession/ConversationView.swift",
                            oldText: "let follow = true\nproxy.scrollTo(\"bottom\")",
                            newText: "@State private var follow = true\nproxy.scrollTo(\"bottom\", anchor: .bottom)"
                        )
                    ],
                    options: [
                        DecisionChoice(optionId: "once", label: "允许一次", kind: "allow_once"),
                        DecisionChoice(optionId: "deny", label: "拒绝", kind: "reject_once")
                    ]
                ),
                agent: .agy,
                workspaceName: "Sololab-Swift"
            ) { choice in
                lastDecisionFeedback = "Antigravity 审批 -> \(choice)"
            }

            PermissionCardView(
                decision: PendingDecision(
                    token: 102,
                    category: .permission,
                    title: "在工作区执行测试命令",
                    toolKind: .execute,
                    detail: "swift scripts/ds-validate.swift && swift test --package-path app",
                    options: [
                        DecisionChoice(optionId: "once", label: "仅本次允许执行", kind: "allow_once"),
                        DecisionChoice(optionId: "prefix", label: "允许本会话执行 swift test 前缀命令（写入会话规则）", kind: "allow_always"),
                        DecisionChoice(optionId: "cancel", label: "拒绝并返回原因给模型", kind: "reject_once")
                    ]
                ),
                agent: .codex,
                workspaceName: "Sololab-Swift"
            ) { choice in
                lastDecisionFeedback = "Codex 长选项审批 -> \(choice)"
            }

            PermissionCardView(
                decision: PendingDecision(
                    token: 103,
                    category: .extensionQuestion,
                    title: "请选择基准测试报告的输出结构",
                    toolKind: .other,
                    detail: "扩展将按所选结构生成对比摘要，不会修改源码文件。",
                    options: [
                        DecisionChoice(optionId: "0", label: "Markdown 对比表格", kind: "allow_once"),
                        DecisionChoice(optionId: "1", label: "按耗时排序的列表", kind: "allow_once"),
                        DecisionChoice(optionId: "2", label: "仅保留异常项", kind: "allow_once")
                    ]
                ),
                agent: .pi,
                workspaceName: "Sololab-Swift"
            ) { choice in
                lastDecisionFeedback = "Pi 扩展询问 -> \(choice)"
            }
        }
    }

    private var failureAndEmptyStagePreview: some View {
        let failedTurns = TurnGrouping.build(blocks: Self.sampleFailureBlocks, isSessionRunning: false)
        let previewChat = Conversation("新聊天", .grok, project: "Sololab-Swift")
        let project = WorkspaceProject(name: "Sololab-Swift", path: "/Users/demo/Developer/Sololab-Swift")

        return VStack(alignment: .leading, spacing: DS.Space.xxl) {
            ForEach(failedTurns) { turn in
                ConversationTurnView(
                    turn: turn,
                    agent: .codex,
                    workspaceName: "Sololab-Swift",
                    answer: { _ in }
                )
            }

            SessionStatusBanner(
                icon: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90",
                message: "上一轮对话在完成前中断，已保留最后保存的本地记录。发送新消息将继续会话。"
            )

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            EmptySessionStageView(chat: previewChat, projectInfo: project)
        }
    }

    private static let sampleCompletedBlocks: [Block] = [
        .prompt("检查消息对话流的滚动锚定与代码块渲染，给出重构总结。", ["ConversationView.swift", "BlockView.swift"]),
        .thought("先读取 ConversationView.swift 确认 onScrollPhaseChange 的触发条件，再核对代码块复制按钮与表格排版。"),
        .tool(ToolItem(
            id: "r1",
            kind: .read,
            title: "读取 ConversationView.swift",
            status: .completed,
            locations: ["app/Sources/Features/FocusSession/ConversationView.swift"]
        )),
        .tool(ToolItem(
            id: "r2",
            kind: .search,
            title: "检索 AttributedString 行内渲染调用",
            status: .completed,
            detail: "Found 1 match in app/Sources/Features/FocusSession/BlockView.swift"
        )),
        .tool(ToolItem(
            id: "e1",
            kind: .edit,
            title: "编辑 BlockView.swift",
            status: .completed,
            diffs: [
                FileDiff(
                    path: "app/Sources/Features/FocusSession/BlockView.swift",
                    oldText: "case let .prose(text):\n    Text(text)\n        .font(DS.Typography.bodyReading)",
                    newText: "case let .prose(text):\n    MarkdownStreamView(text: text, isStreaming: false)"
                )
            ]
        )),
        .decisionRecord(DecisionReceipt(
            category: .permission,
            title: "运行设计系统校验脚本",
            choice: "允许一次",
            outcome: .selected
        )),
        .tool(ToolItem(
            id: "x1",
            kind: .execute,
            title: "执行 ds-validate.swift",
            status: .completed,
            terminalOutput: "Design system check passed (0 new errors, 0 baseline entries)."
        )),
        .plan(PlanSnapshot(
            planId: "p-main",
            entries: [
                PlanEntry(content: "核对 DESIGN.md 语义令牌与圆角层级", status: .completed),
                PlanEntry(content: "实现过程自动收束与块级流式 Markdown", status: .completed),
                PlanEntry(content: "完成四家 CLI 真实多轮回放采样", status: .inProgress)
            ]
        )),
        .prose("""
        已完成对话流视图层改造，核心调整如下：

        | 模块 | 表面语义 | 关键行为 |
        | --- | :--- | ---: |
        | 过程收束组 | `surface-canvas` | 正文输出后自动折叠 |
        | 单栏文件差异 | `surface-sunken` | 区分空文件与缺失快照 |
        | 权限审批卡 | `surface-raised` | 持久授权禁止默认高亮 |

        > 所有正文与内联块保持不透明表面，仅悬浮输入框与回到最新胶囊使用 Liquid Glass。

        - [x] 支持跨分片未闭合代码围栏平滑过渡
        - [x] 过滤非 `https` / `mailto` 外部链接协议

        ```swift
        let turns = TurnGrouping.build(blocks: chat.blocks, isSessionRunning: chat.running)
        if autoFollowOutput && follow {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
        ```
        """)
    ]

    private static let sampleStreamingBlocks: [Block] = [
        .prompt("实时流式输出一段未闭合的代码块，并保持当前工具组展开。", []),
        .thought("正在验证流式分片到达时的布局稳定性，确保上方段落不会重排抖动。"),
        .tool(ToolItem(
            id: "s1",
            kind: .read,
            title: "读取 MarkdownBlockParser.swift",
            status: .completed
        )),
        .tool(ToolItem(
            id: "s2",
            kind: .execute,
            title: "运行 cargo test --workspace",
            status: .inProgress,
            terminalOutput: "running 11 tests\ntest session::tests::synthetic_cli_fixtures_reduce_to_expected_blocks ... ok"
        )),
        .prose("""
        下面展示跨分片未闭合代码围栏的实时渲染状态：

        ```swift
        struct StreamingFenceExample {
            let revision: UInt64
        """)
    ]

    private static let sampleFailureBlocks: [Block] = [
        .prompt("运行单测并检查失败工具是否会保持展开。", []),
        .thought("执行测试命令，若退出码非零则保留完整错误现场供排查。"),
        .tool(ToolItem(
            id: "f1",
            kind: .execute,
            title: "执行 swift test --filter LegacySuite",
            status: .failed,
            terminalOutput: "error: no tests found matching 'LegacySuite'\nexit status 1"
        )),
        .prose("测试命令返回非零退出码，上方工具组已自动保持展开以便直接查看终端输出。"),
        .note("已停止")
    ]
}
