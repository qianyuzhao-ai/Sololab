import SololabCore
import SwiftUI

struct KitchenSinkConversationSection: View {
    @State private var scenario = 0
    @State private var lastDecisionFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.lg) {
                sectionHeader(
                    "8. Conversation Stream · 消息对话流全状态预览与 ACP 协议逐帧回放",
                    subtitle: "默认展示 output-and-ui.md 四组协议样本的逐帧/连续回放与「实时 vs 历史」对照，不调用真实 CLI。"
                )

                Spacer()

                Picker("对话流场景", selection: $scenario) {
                    Text("协议逐帧回放").tag(0)
                    Text("自动收束完整轮次").tag(1)
                    Text("审批与扩展问答").tag(2)
                    Text("异常与空舞台").tag(3)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            switch scenario {
            case 0:
                ACPFrameReplayPlayground()
            default:
                VStack(alignment: .leading, spacing: DS.Space.xxl) {
                    switch scenario {
                    case 1:
                        completedAutoCollapsedPreview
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

            QuestionSummaryCardView(
                summary: QuestionSummarySnapshot(
                    id: "qa-demo",
                    title: "交互问答",
                    status: .completed,
                    items: [
                        QuestionPromptItem(
                            question: "对于单轮回复中的思考链与工具调用组织关系，你更倾向哪种阅读节奏？",
                            options: [
                                "时序线性流 + 连续工具紧凑成组",
                                "完成后自动收束过程（自动合拢为一行摘要）"
                            ],
                            answer: "完成后自动收束过程（自动合拢为一行摘要）",
                            multiSelect: false
                        )
                    ]
                ),
                agent: .agy
            )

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
            locations: ["app/Sources/Features/FocusSession/ConversationView.swift"],
            rawInputJSON: #"{"Path":"/Users/demo/Sololab-Swift/app/Sources/Features/FocusSession/ConversationView.swift","StartLine":1}"#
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
        .questionSummary(QuestionSummarySnapshot(
            id: "qa-1",
            title: "提问确认",
            status: .completed,
            items: [
                QuestionPromptItem(
                    question: "内联计划块是否常驻外置？",
                    options: ["常驻可见（不折入过程组）", "随工具一起收起"],
                    answer: "常驻可见（不折入过程组）",
                    multiSelect: false
                )
            ]
        )),
        .plan(PlanSnapshot(
            planId: "p-main",
            entries: [
                PlanEntry(content: "核对 DESIGN.md 语义令牌与圆角层级", status: .completed),
                PlanEntry(content: "实现过程自动收束与块级流式 Markdown", status: .completed),
                PlanEntry(content: "完成四家 CLI 真实多轮回放采样", status: .inProgress)
            ]
        )),
        .tool(ToolItem(
            id: "sub1",
            kind: .other,
            title: "invoke_subagent",
            status: .completed,
            rawInputJSON: #"{"TypeName":"research","Role":"Codebase Researcher","Prompt":"Inspect MarkdownStreamView"}"#
        )),
        .prose("""
        已完成对话流视图层改造，核心调整如下：

        > [!IMPORTANT]
        > 所有色彩、圆角与间距严格读取 `DESIGN.md` 语义令牌，亮暗双主题自动适配。

        > [!TIP]
        > 工作区内 `file://` 行号引用已支持沙盒校验与快捷定位。

        | 模块 | 表面语义 | 关键行为 |
        | --- | :--- | ---: |
        | 过程收束组 | `surface-canvas` | 正文输出后自动折叠 |
        | 单栏文件差异 | `surface-sunken` | 区分空文件与缺失快照 |
        | 扩展问答卡 | `surface-sunken` | 常驻可见不被工具组吞没 |

        ````carousel
        ```swift
        // 第 1 页：热连接驻留
        let turns = TurnGrouping.build(blocks: chat.blocks, isSessionRunning: chat.running)
        ```
        <!-- slide -->
        ```swift
        // 第 2 页：自动跟随最新消息
        if autoFollowOutput && follow {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
        ```
        ````

        ```mermaid
        flowchart LR
            A["SwiftUI 画布"] --> B["UniFFI 桥接"]
            B --> C["Rust 内核"]
            C --> D["agy acp 热连接"]
        ```
        """)
    ]

    private static let sampleFailureBlocks: [Block] = [
        .prompt("运行单测并检查失败工具与失效审批标注。", []),
        .decisionRecord(DecisionReceipt(
            category: .permission,
            title: "写入临时测试配置",
            choice: nil,
            outcome: .expired
        )),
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

// MARK: - Frame-by-Frame ACP Protocol Replay & Live vs History Diff

private struct ReplayFixtureGroup: Identifiable {
    let id: String
    let label: String
    let agent: Agent
    let expectedSummary: String
    let frames: [String]
}

private struct ACPFrameReplayPlayground: View {
    @State private var selectedGroupID = "pi-demo"
    @State private var frameCursor: Int = 2
    @State private var isPlaying = false
    @State private var compareHistory = true
    @State private var showRawFrame = false
    @State private var selectedAnswerLog: String?
    @State private var playTask: Task<Void, Never>?

    private var currentGroup: ReplayFixtureGroup {
        Self.groups.first { $0.id == selectedGroupID } ?? Self.groups[0]
    }

    private var clampedCursor: Int {
        min(max(0, frameCursor), currentGroup.frames.count)
    }

    private var activeSlice: [String] {
        Array(currentGroup.frames.prefix(clampedCursor))
    }

    var body: some View {
        let liveView = replayAcpFrames(
            sessionId: currentGroup.id,
            lines: activeSlice,
            asHistory: false
        )
        let historyView = replayAcpFrames(
            sessionId: currentGroup.id,
            lines: activeSlice,
            asHistory: true
        )

        VStack(alignment: .leading, spacing: DS.Space.lg) {
            controlBar

            HStack(spacing: DS.Space.md) {
                Text("预期结果：\(currentGroup.expectedSummary)")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)

                Spacer()

                if let ctx = liveView.contextUsage, ctx.size > 0 {
                    let pct = Int(min(100, round(Double(ctx.used) * 100.0 / Double(ctx.size))))
                    HStack(spacing: DS.Space.xs) {
                        ContextUsageRingView(usage: ctx, percent: pct)
                        Text("\(pct)%")
                            .font(DS.Typography.captionMedium)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }

                if let title = liveView.sessionTitle {
                    Text("会话标题：\(title)")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                if !liveView.availableCommands.isEmpty {
                    Text("命令：\(liveView.availableCommands.map { "/" + $0.name }.joined(separator: " "))")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.sm)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))

            if showRawFrame && clampedCursor > 0 {
                JSONTreeSectionView(
                    title: "第 \(clampedCursor) 帧原始 JSON-RPC 输入",
                    rawText: currentGroup.frames[clampedCursor - 1],
                    defaultExpanded: true
                )
            }

            if let log = selectedAnswerLog {
                SessionStatusBanner(icon: "checkmark.bubble", message: log)
            }

            if compareHistory {
                HStack(alignment: .top, spacing: DS.Space.xl) {
                    replayColumn(
                        heading: "实时流视图（Live · 含交互审批与扩展问答）",
                        snapshot: liveView,
                        isHistory: false
                    )
                    replayColumn(
                        heading: "历史回放视图（session/load · 不恢复审批按钮）",
                        snapshot: historyView,
                        isHistory: true
                    )
                }
            } else {
                replayColumn(
                    heading: "实时流视图（Live）",
                    snapshot: liveView,
                    isHistory: false
                )
            }
        }
        .padding(DS.Space.xl)
        .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
        .onChange(of: selectedGroupID) { _, _ in
            stopPlayback()
            selectedAnswerLog = nil
            frameCursor = currentGroup.frames.count
        }
        .onDisappear {
            stopPlayback()
        }
    }

    private var controlBar: some View {
        HStack(spacing: DS.Space.md) {
            Picker("样本组", selection: $selectedGroupID) {
                ForEach(Self.groups) { group in
                    Text(group.label).tag(group.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            Spacer(minLength: DS.Space.sm)

            Text("帧 \(clampedCursor)/\(currentGroup.frames.count)")
                .font(DS.Typography.captionMedium)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)

            ActionButton(
                isPlaying ? "暂停" : "连续播放",
                systemImage: isPlaying ? "pause.fill" : "play.fill",
                variant: .primary
            ) {
                togglePlayback()
            }

            ActionButton("逐帧", systemImage: "forward.frame.fill", variant: .secondary) {
                stopPlayback()
                if frameCursor >= currentGroup.frames.count {
                    frameCursor = 1
                } else {
                    frameCursor += 1
                }
            }

            ActionButton("重放", systemImage: "arrow.counterclockwise", variant: .secondary) {
                stopPlayback()
                selectedAnswerLog = nil
                frameCursor = 0
            }

            IconButton(
                compareHistory ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                label: "切换实时与历史并排对照"
            ) {
                compareHistory.toggle()
            }

            IconButton(
                showRawFrame ? "curlybraces.square.fill" : "curlybraces.square",
                label: "查看当前 JSON-RPC 帧"
            ) {
                showRawFrame.toggle()
            }
        }
    }

    private func replayColumn(heading: String, snapshot: TurnView, isHistory: Bool) -> some View {
        var blocks = snapshot.blocks.map(Block.init)
        if let decision = snapshot.decision {
            blocks.append(.pendingDecision(PendingDecision(
                token: decision.token,
                category: decision.category,
                title: decision.title,
                toolKind: decision.toolKind,
                detail: decision.detail,
                diffs: decision.diffs,
                options: decision.options
            )))
        }
        let isStillStreaming = !isHistory && clampedCursor < currentGroup.frames.count
        let turns = TurnGrouping.build(blocks: blocks, isSessionRunning: isStillStreaming)

        return VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(spacing: DS.Space.sm) {
                AgentBadge(agent: currentGroup.agent, showsName: true, isRunning: isStillStreaming)
                Text("·")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                Text(heading)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer()
            }

            if turns.isEmpty {
                Text(clampedCursor == 0 ? "已重置到第 0 帧，点击「逐帧」或「连续播放」查看事件归约过程。" : "当前样本帧无可见消息块（例如仅收到用量或连接级设置通知）。")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .padding(.vertical, DS.Space.xl)
            } else {
                ForEach(turns) { turn in
                    ConversationTurnView(
                        turn: turn,
                        agent: currentGroup.agent,
                        workspaceName: "Sololab-Swift"
                    ) { choice in
                        selectedAnswerLog = "已提交选项：\(choice)（对应原始 optionId 回传）"
                    }
                }
            }
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
    }

    private func togglePlayback() {
        if isPlaying {
            stopPlayback()
            return
        }
        if frameCursor >= currentGroup.frames.count {
            frameCursor = 0
        }
        isPlaying = true
        let total = currentGroup.frames.count
        playTask = Task {
            while !Task.isCancelled && frameCursor < total {
                try? await Task.sleep(for: .milliseconds(550))
                if Task.isCancelled { break }
                frameCursor += 1
            }
            isPlaying = false
        }
    }

    private func stopPlayback() {
        playTask?.cancel()
        playTask = nil
        isPlaying = false
    }

    // 1x1 tiny valid PNG base64 for inline multimodal preview
    private static let tinySamplePNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    private static let groups: [ReplayFixtureGroup] = [
        ReplayFixtureGroup(
            id: "pi-demo",
            label: "pi-demo · 扩展问答",
            agent: .pi,
            expectedSummary: "一次扩展选择题、上下文 25%，未提供费用，历史视图不恢复按钮",
            frames: [
                #"{"jsonrpc": "2.0", "method": "session/request_permission", "id": 7, "params": {"sessionId": "pi-demo", "toolCall": {"toolCallId": "q1", "title": "选择输出格式", "rawInput": {"method": "select"}}, "options": [{"optionId": "0", "name": "表格", "kind": "allow_once"}, {"optionId": "1", "name": "列表", "kind": "allow_once"}]}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "pi-demo", "update": {"sessionUpdate": "usage_update", "used": 250, "size": 1000}}}"#
            ]
        ),
        ReplayFixtureGroup(
            id: "agy-demo",
            label: "agy-demo · 单份差异",
            agent: .agy,
            expectedSummary: "一条已完成的 edit，保留标题，展开仅见一份最新 a.txt 差异",
            frames: [
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "agy-demo", "update": {"sessionUpdate": "tool_call", "toolCallId": "edit1", "kind": "edit", "title": "编辑 a.txt", "status": "pending"}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "agy-demo", "update": {"sessionUpdate": "tool_call_update", "toolCallId": "edit1", "status": "in_progress", "content": [{"type": "diff", "path": "/demo/a.txt", "oldText": "原文", "newText": "预览"}]}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "agy-demo", "update": {"sessionUpdate": "tool_call_update", "toolCallId": "edit1", "status": "completed", "content": [{"type": "diff", "path": "/demo/a.txt", "oldText": "原文", "newText": "完成"}]}}}"#
            ]
        ),
        ReplayFixtureGroup(
            id: "codex-demo",
            label: "codex-demo · 计划与围栏",
            agent: .codex,
            expectedSummary: "同一计划只保留「读取、验证」最终快照，跨分片代码围栏合成一个 Swift 代码块",
            frames: [
                ##"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "codex-demo", "update": {"sessionUpdate": "plan_update", "plan": {"type": "markdown", "planId": "p1", "content": "# 计划\n读取"}}}}"##,
                ##"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "codex-demo", "update": {"sessionUpdate": "plan_update", "plan": {"type": "markdown", "planId": "p1", "content": "# 计划\n读取、验证"}}}}"##,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "codex-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "```swi"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "codex-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "ft\nprint(1)\n```"}}}}"#
            ]
        ),
        ReplayFixtureGroup(
            id: "grok-demo",
            label: "grok-demo · 思考与计划",
            agent: .grok,
            expectedSummary: "握手设置通知不占行，思考、两步计划与正文分别可见",
            frames: [
                #"{"jsonrpc": "2.0", "method": "_x.ai/settings/update", "params": {}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "grok-demo", "update": {"sessionUpdate": "agent_thought_chunk", "content": {"type": "text", "text": "检查测试结果。"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "grok-demo", "update": {"sessionUpdate": "plan", "entries": [{"content": "读取", "priority": "medium", "status": "completed"}, {"content": "验证", "priority": "medium", "status": "completed"}]}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "grok-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "验证通过。"}}}}"#
            ]
        ),
        ReplayFixtureGroup(
            id: "full-demo",
            label: "综合流 · 多模态与问答",
            agent: .agy,
            expectedSummary: "覆盖用户分片合并、交互问答卡、图文音频资源混排、未知块占位与动态命令",
            frames: [
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "user_message_chunk", "messageId": "u1", "content": {"type": "text", "text": "核对多模态与"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "user_message_chunk", "messageId": "u1", "content": {"type": "text", "text": "扩展问答回放。"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "tool_call", "toolCallId": "qa1", "title": "需求对齐", "status": "completed", "rawInput": {"questions": [{"question": "需要补齐哪些模块？", "options": ["扩展问答与上下文占用", "多模态与逐帧回放器"]}]}, "rawOutput": "A1: 扩展问答与上下文占用, 多模态与逐帧回放器"}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "agent_message_chunk", "messageId": "a1", "content": {"type": "text", "text": "已生成截图缩略图、音频与文件引用："}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "image", "name": "preview.png", "mimeType": "image/png", "data": "\#(tinySamplePNG)"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "audio", "name": "voice-note.wav", "mimeType": "audio/wav"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "resource_link", "name": "output-and-ui.md", "uri": "https://agentclientprotocol.com/protocol/v1/content", "mimeType": "text/markdown"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "custom_widget"}}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "available_commands_update", "availableCommands": [{"name": "/compact", "description": "压缩上下文"}]}}}"#,
                #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "full-demo", "update": {"sessionUpdate": "session_info_update", "title": "多模态与问答验收"}}}"#
            ]
        )
    ]
}
