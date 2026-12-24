import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct ConversationStreamTests {
    @Test func questionnaireRetainsDraftsAndSubmitsAllAnswersTogether() throws {
        let items = [
            QuestionPromptItem(question: "格式？", options: ["表格", "列表"]),
            QuestionPromptItem(question: "内容？", options: ["文件", "工具"], multiSelect: true),
            QuestionPromptItem(question: "备注？")
        ]
        let question = QuestionSummarySnapshot(status: .pending, items: items)
        let blocks: [Block] = [.questionSummary(question)]
        guard case let .questionSummary(_, pending) = TurnGrouping.build(
            blocks: blocks, isSessionRunning: false
        )[0].items.first else {
            Issue.record("缺少多题问答卡片")
            return
        }
        #expect(pending.acceptsAnswers)
        var drafts = [0: QuestionDraft(), 1: QuestionDraft(), 2: QuestionDraft()]
        drafts[0]?.toggle(0, multiple: false)
        drafts[1]?.toggle(1, multiple: true)
        drafts[1]?.toggle(0, multiple: true)
        drafts[1]?.toggleOther(multiple: true)
        drafts[2]?.other = "简短\nA1: 补充"
        #expect(Questionnaire.message(for: items, drafts: drafts) == nil)
        drafts[1]?.other = "耗时"
        drafts[0]?.toggleOther(multiple: false)
        #expect(drafts[0]?.selected.isEmpty == true)
        drafts[0]?.toggle(1, multiple: false)
        let message = try #require(Questionnaire.message(for: items, drafts: drafts))
        #expect(message == "A1: 列表\nA2: 文件, 工具, 耗时\nA3: 简短\n  A1: 补充")
        let turns = TurnGrouping.build(blocks: blocks + [.prompt(message, [])], isSessionRunning: true)
        guard case let .questionSummary(_, done) = turns[0].items.first else {
            Issue.record("缺少回答记录")
            return
        }
        #expect(!done.acceptsAnswers)
        #expect(done.items.map(\.answer) == ["列表", "文件, 工具, 耗时", "简短\nA1: 补充"])
    }

    @Test func numberedQuestionEchoAndReply() throws {
        let question = QuestionSummarySnapshot(id: "qa", status: .inProgress, items: [
            QuestionPromptItem(question: "格式？", options: ["表格", "列表"])
        ])
        let echo = "格式？\n\n- [1] 表格\n- [2] 列表"
        let blocks: [Block] = [.questionSummary(question), .prose(echo)]
        let turn = TurnGrouping.build(blocks: blocks, isSessionRunning: false)[0]
        #expect(turn.items.count == 1)
        #expect(turn.copyableReply == echo)
        guard case let .questionSummary(_, pending) = turn.items.first else {
            Issue.record("缺少问答卡片")
            return
        }
        #expect(pending.acceptsAnswers)

        for reply in ["1", "列表", "3", "换个话题"] {
            let turns = TurnGrouping.build(blocks: blocks + [.prompt(reply, [])], isSessionRunning: true)
            guard case let .questionSummary(_, previous) = turns[0].items.first else {
                Issue.record("缺少历史问答卡片")
                return
            }
            #expect(!previous.acceptsAnswers)
            #expect(previous.superseded)
            #expect(previous.items[0].answer == ["1": "表格", "列表": "列表"][reply])
            #expect(turns[1].prompt?.text == reply)
        }
        for text in ["格式？\n- [1] 表格", echo + "\n额外说明", "格式？\n- [1] 列表\n- [2] 表格"] {
            let partial = TurnGrouping.build(blocks: [.questionSummary(question), .prose(text)], isSessionRunning: true)
            #expect(partial[0].items.count == 2)
        }
    }

    @Test func replyRevealKeepsGraphemesAndFormattingAndBoundsLag() {
        let text = MarkdownInlineFormatter.attributed("中👩🏽‍💻**文**结束")
        func visible(_ position: Double) -> AttributedString {
            RevealedText(text: text, count: text.characters.count, animatableData: position).visibleText
        }
        #expect(String(visible(2).characters) == "中👩🏽‍💻")
        #expect(visible(3).runs.last?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(visible(-1).characters.isEmpty)
        #expect(visible(5) == text)
        #expect(visible(120) == text)
        let burst = AttributedString(String(repeating: "字", count: 200))
        #expect(RevealedText(text: burst, count: 200, animatableData: 0).visibleText.characters.count == 152)
    }

    @Test func onlyLatestTurnChangesDuringStreamingAndCompletion() {
        let blocks: [Block] = [.prose("历史"), .prompt("问题", []), .prose("回复")]
        let before = TurnGrouping.split(blocks)
        let after = TurnGrouping.split(Array(blocks.dropLast()) + [.prose("回复完成")])
        #expect(before.count == 2)
        #expect(before[0] == after[0])
        #expect(before[1].id == after[1].id)
        let done = TurnGrouping.render(after[1], running: false)
        #expect(done.copyableReply == "回复完成")
        #expect(done.items == [.prose(id: "turn-1-b-0", text: "回复完成", isStreaming: false)])
    }

    @Test func markdownParserHandlesStreamingCodeFencesTablesListsAndLinkSafety() {
        // 1. Streaming unclosed fence across chunks
        let partial = "前导说明\n\n```swi"
        let partialBlocks = MarkdownBlockParser.parse(partial)
        #expect(partialBlocks == [
            .paragraph(text: "前导说明"),
            .codeFence(language: "swi", code: "", isClosed: false)
        ])

        let midStream = "前导说明\n\n```swift\nlet x = 1"
        let midBlocks = MarkdownBlockParser.parse(midStream)
        #expect(midBlocks == [
            .paragraph(text: "前导说明"),
            .codeFence(language: "swift", code: "let x = 1", isClosed: false)
        ])

        let completed = """
        # 标题一

        > 引用第一行
        > 引用第二行

        - [x] 已完成任务
        - [ ] 待办任务

        | 名称 | 对齐 | 数值 |
        | :--- | :---: | ---: |
        | Alpha | 居中 | 42 |

        ```swift
        let x = 1
        ```
        """
        let fullBlocks = MarkdownBlockParser.cachedBlocks(for: completed, isStreaming: false)
        let cachedHit = MarkdownBlockParser.cachedBlocks(for: completed, isStreaming: false)
        #expect(fullBlocks == cachedHit)
        #expect(fullBlocks.count == 5)
        #expect(fullBlocks[0] == .heading(level: 1, text: "标题一"))
        #expect(fullBlocks[1] == .blockquote(text: "引用第一行\n引用第二行"))
        #expect(fullBlocks[2] == .list(items: [
            MarkdownListItem(indentLevel: 0, ordinal: nil, checkbox: true, text: "已完成任务"),
            MarkdownListItem(indentLevel: 0, ordinal: nil, checkbox: false, text: "待办任务")
        ]))
        #expect(fullBlocks[3] == .table(
            headers: ["名称", "对齐", "数值"],
            alignments: [.leading, .center, .trailing],
            rows: [["Alpha", "居中", "42"]]
        ))
        #expect(fullBlocks[4] == .codeFence(language: "swift", code: "let x = 1", isClosed: true))

        // 2. Link scheme filtering: allow https/mailto, strip file/javascript
        let safeAttr = MarkdownInlineFormatter.attributed("[文档](https://example.com) 与 [本地](file:///etc/hosts) 与 [脚本](javascript:alert(1))")
        let activeLinks = safeAttr.runs.compactMap(\.link)
        #expect(activeLinks.count == 1)
        #expect(activeLinks.first?.absoluteString == "https://example.com")
    }

    @Test func unifiedDiffBuilderDistinguishesMissingEmptyAndModifiedSnapshots() {
        let noSnapshot = UnifiedDiffBuilder.buildLines(oldText: nil, newText: "a\nb")
        #expect(noSnapshot.count == 2 && noSnapshot.allSatisfy { $0.kind == .context })
        let unknown = UnifiedDiffBuilder.lineStats(oldText: nil, newText: "a\nb")
        #expect(unknown.added == 0 && unknown.removed == 0)

        let newFile = UnifiedDiffBuilder.lineStats(oldText: "", newText: "line1\nline2\n")
        #expect(newFile.added == 2 && newFile.removed == 0)

        let modified = UnifiedDiffBuilder.lineStats(
            oldText: "keep\nold1\nold2\ntail",
            newText: "keep\nnew1\ntail"
        )
        #expect(modified.added == 1 && modified.removed == 2)
    }

    @Test func turnGroupingDefaultsProcessGroupsCollapsedAndKeepsPlanVisible() {
        // 1. Waiting for first chunk
        let waiting = TurnGrouping.build(blocks: [.prompt("你好", [])], isSessionRunning: true)
        #expect(waiting.count == 1)
        #expect(waiting[0].isWaitingFirstOutput && waiting[0].items.isEmpty)

        // 2. Live process defaults to collapsed while exposing live frontier status on its summary row
        let liveBlocks: [Block] = [
            .prompt("重构", ["a.swift"]),
            .thought("先读文件"),
            .tool(ToolItem(id: "t1", kind: .read, title: "Read a.swift", status: .inProgress))
        ]
        let liveTurns = TurnGrouping.build(blocks: liveBlocks, isSessionRunning: true)
        guard case let .processGroup(liveGroup) = liveTurns[0].items.first else {
            Issue.record("Expected live processGroup")
            return
        }
        #expect(liveGroup.isLiveFrontier && liveGroup.shouldAutoCollapse)
        #expect(liveGroup.summaryTitle.contains("正在执行 1 步操作"))

        // 3. Process stays collapsed when prose begins or turn finishes, while Plan stays outside
        let streamedWithPlanAndProse: [Block] = [
            .prompt("重构", ["a.swift"]),
            .thought("先读文件"),
            .tool(ToolItem(id: "t1", kind: .read, title: "Read a.swift", status: .completed)),
            .plan(PlanSnapshot(planId: "p1", entries: [PlanEntry(content: "步骤一", status: .completed)])),
            .tool(ToolItem(
                id: "t2",
                kind: .edit,
                title: "Edit a.swift",
                status: .completed,
                diffs: [FileDiff(path: "/repo/a.swift", oldText: "a", newText: "b\nc")]
            )),
            .prose("已完成修改。")
        ]
        let collapsedTurns = TurnGrouping.build(blocks: streamedWithPlanAndProse, isSessionRunning: true)
        #expect(collapsedTurns[0].items.count == 4)
        if case let .processGroup(firstGroup) = collapsedTurns[0].items[0] {
            #expect(!firstGroup.isLiveFrontier && firstGroup.shouldAutoCollapse)
        } else {
            Issue.record("Expected first collapsed processGroup")
        }
        if case .plan = collapsedTurns[0].items[1] {
            // Plan stays top-level and visible
        } else {
            Issue.record("Expected top-level plan item")
        }
        if case let .processGroup(secondGroup) = collapsedTurns[0].items[2] {
            #expect(!secondGroup.isLiveFrontier && secondGroup.shouldAutoCollapse)
            #expect(secondGroup.aggregateDiffStats?.added == 2)
            #expect(secondGroup.aggregateDiffStats?.removed == 1)
        } else {
            Issue.record("Expected second collapsed processGroup")
        }
        #expect(collapsedTurns[0].copyableReply == "已完成修改。")

        // 4. Failed tool still defaults to collapsed while surfacing failure count in the summary row
        let failedBlocks: [Block] = [
            .prompt("跑测试", []),
            .tool(ToolItem(id: "f1", kind: .execute, title: "swift test", status: .failed, terminalOutput: "exit 1")),
            .prose("测试失败。")
        ]
        let failedTurns = TurnGrouping.build(blocks: failedBlocks, isSessionRunning: false)
        guard case let .processGroup(failedGroup) = failedTurns[0].items.first else {
            Issue.record("Expected processGroup for failed tool")
            return
        }
        #expect(failedGroup.hasFailure && failedGroup.shouldAutoCollapse)
        #expect(failedGroup.summaryTitle.contains("1 步操作（1 项失败）"))
    }

    @Test func richACPStreamRoundTripThroughEngineBridge() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        emit() { printf '%s\n' "$1"; }
        IFS= read -r _
        emit '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"embeddedContext":true}}}}'
        IFS= read -r _
        emit '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"rich-1","models":{"currentModelId":"gemini-pro"}}}'
        IFS= read -r _
        emit '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"rich-1","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"分析差异。"}}}}'
        emit '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"rich-1","update":{"sessionUpdate":"plan","entries":[{"content":"修改文件","status":"completed"}]}}}'
        emit '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"rich-1","update":{"sessionUpdate":"tool_call","toolCallId":"e1","kind":"edit","title":"编辑 demo.swift","status":"completed","content":[{"type":"diff","path":"/tmp/demo.swift","oldText":"old","newText":"new"}]}}}'
        emit '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"rich-1","update":{"sessionUpdate":"usage_update","used":400,"size":2000,"cost":{"currency":"USD","amount":0.25}}}}'
        emit '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"rich-1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"```swift\nlet ok = true\n```"}}}}'
        emit '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":300,"cachedReadTokens":80,"outputTokens":12,"thoughtTokens":2,"totalTokens":312}}}'
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let db = root.appendingPathComponent("test.db")
        let store = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }

        let chat = store.current
        let initialRevision = chat.streamRevision
        chat.draft = "执行结构化流测试"
        engine.send(chat)
        for _ in 0..<300 where chat.running {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!chat.running)
        #expect(chat.streamRevision > initialRevision)
        #expect(chat.contextUsage == ContextUsage(used: 400, size: 2000))
        let usage = try #require(chat.usage.first)
        #expect(chat.usage.count == 1)
        #expect(usage.total == 312 && usage.input == 300 && usage.output == 12)
        #expect(usage.model == "gemini-pro" && usage.cachedRead == 80 && usage.thought == 2)
        #expect(usage.cost == UsageCost(amount: 0.25, currency: "USD"))
        let restored = WorkbenchStore.openWorkspace(at: db, legacy: nil)
        #expect(restored.current.usage == [usage])
        try #require(chat.blocks.count == 5)
        #expect(chat.blocks[1] == .thought("分析差异。"))
        #expect(chat.blocks[2] == .plan(PlanSnapshot(entries: [PlanEntry(content: "修改文件", status: .completed)])))
        if case let .tool(tool) = chat.blocks[3] {
            #expect(tool.kind == .edit && tool.status == .completed && tool.diffs.count == 1)
        } else {
            Issue.record("Expected structured edit tool block")
        }
        #expect(chat.blocks[4] == .prose("```swift\nlet ok = true\n```"))
    }

    @Test func multimodalQuestionSummaryJSONTreeAndLiveVsHistoryReplay() {
        // 1. JSON structure tree parsing
        let tree = JSONTreeNodeValue.parse(from: #"{"Path":"/tmp/a.swift","Lines":[1,2]}"#)
        #expect(tree != nil)
        #expect(JSONTreeNodeValue.parse(from: "plain string output") == nil)

        // 2. QuestionSummary & Media remain top-level visible outside ProcessGroup
        let blocks: [Block] = [
            .prompt("开始", []),
            .thought("先准备问题"),
            .questionSummary(QuestionSummarySnapshot(
                id: "qa-1",
                title: "扩展问答",
                status: .completed,
                items: [QuestionPromptItem(question: "格式？", options: ["表格", "列表"], answer: "表格", multiSelect: false)]
            )),
            .media(MediaPayload(
                kind: .image,
                mimeType: "image/png",
                name: "shot.png",
                uri: nil,
                dataBase64: nil,
                textPreview: nil,
                byteSize: 128
            )),
            .prose("按表格输出。")
        ]
        let turns = TurnGrouping.build(blocks: blocks, isSessionRunning: false)
        #expect(turns.count == 1)
        #expect(turns[0].items.count == 4)
        if case let .processGroup(group) = turns[0].items[0] {
            #expect(group.shouldAutoCollapse)
        } else {
            Issue.record("Expected collapsed thought group before QuestionSummary")
        }
        if case .questionSummary = turns[0].items[1] {
        } else {
            Issue.record("Expected top-level QuestionSummary item")
        }
        if case .media = turns[0].items[2] {
        } else {
            Issue.record("Expected top-level Media item")
        }

        // 3. UniFFI frame-by-frame replay: Live vs History isolation for pi-demo
        let piFrames = [
            #"{"jsonrpc": "2.0", "method": "session/request_permission", "id": 7, "params": {"sessionId": "pi-demo", "toolCall": {"toolCallId": "q1", "title": "选择输出格式", "rawInput": {"method": "select"}}, "options": [{"optionId": "0", "name": "表格", "kind": "allow_once"}, {"optionId": "1", "name": "列表", "kind": "allow_once"}]}}"#,
            #"{"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "pi-demo", "update": {"sessionUpdate": "usage_update", "used": 250, "size": 1000}}}"#
        ]
        let live = replayAcpFrames(sessionId: "pi-demo", lines: piFrames, asHistory: false)
        let history = replayAcpFrames(sessionId: "pi-demo", lines: piFrames, asHistory: true)
        #expect(live.decision?.category == .extensionQuestion)
        #expect(live.decision?.title == "选择输出格式")
        #expect(history.decision == nil)

        let chat = Conversation("测试", .pi)
        chat.contextUsage = live.contextUsage
        #expect(chat.contextUsagePercent == 25)

        // 4. Slash `/` skill trigger query & filtering
        #expect(SkillCatalog.activeSlashQuery(in: "/") == "")
        #expect(SkillCatalog.activeSlashQuery(in: "/com") == "com")
        #expect(SkillCatalog.activeSlashQuery(in: "/compact now") == nil)
        #expect(SkillCatalog.activeSlashQuery(in: "普通提问 / 路径") == nil)

        let skills = [
            SlashCommandItem(name: "compact", description: "压缩上下文"),
            SlashCommandItem(name: "plan", description: "进入分步规划")
        ]
        let filtered = SkillCatalog.filter(skills: skills, query: "规")
        #expect(filtered.map(\.name) == ["plan"])

        // 4b. Grouped command/skill separation & canonical deduplication across agents
        let localSkills = [
            SlashCommandItem(name: "design-md", description: "Synthesize DESIGN.md"),
            SlashCommandItem(name: "stitch::code-to-design", description: "Convert code to Stitch"),
            SlashCommandItem(name: "custom-local", description: "Project-only skill")
        ]

        let agySections = SkillCatalog.groupedSections(
            agent: .agy,
            chatCommands: [
                SlashCommandItem(name: "goal", description: "Run until goal is done"),
                SlashCommandItem(name: "compact", description: "Compact conversation"),
                SlashCommandItem(name: "figma-use", description: "Use Figma MCP"),
                SlashCommandItem(name: "design-md", description: "ACP copy")
            ],
            catalogCommands: [],
            localSkills: localSkills
        )
        #expect(agySections.commands.map(\.name) == ["goal", "compact"])
        #expect(agySections.skills.map(\.name) == ["figma-use", "design-md", "stitch::code-to-design", "custom-local"])

        let codexSections = SkillCatalog.groupedSections(
            agent: .codex,
            chatCommands: [
                SlashCommandItem(name: "status", description: "Display status"),
                SlashCommandItem(name: "review", description: "Review changes"),
                SlashCommandItem(name: "$design-md", description: "Codex skill"),
                SlashCommandItem(name: "$emil-animate", description: "Web animation skill")
            ],
            catalogCommands: [],
            localSkills: localSkills
        )
        #expect(codexSections.commands.map(\.name) == ["status", "review"])
        #expect(codexSections.skills.map(\.name) == ["$design-md", "$emil-animate", "stitch::code-to-design", "custom-local"])

        let piSections = SkillCatalog.groupedSections(
            agent: .pi,
            chatCommands: [
                SlashCommandItem(name: "session", description: "Show session stats"),
                SlashCommandItem(name: "skill:design-md", description: "Pi skill")
            ],
            catalogCommands: [],
            localSkills: localSkills
        )
        #expect(piSections.commands.map(\.name) == ["session"])
        #expect(piSections.skills.map(\.name) == ["skill:design-md"])

        let grokSections = SkillCatalog.groupedSections(
            agent: .grok,
            chatCommands: [
                SlashCommandItem(name: "compact", description: "Compress history"),
                SlashCommandItem(name: "deep-research", description: "Workflow: Research a query"),
                SlashCommandItem(name: "learn", description: "Learn from Grok sessions"),
                SlashCommandItem(name: "stitch-code-to-design", description: "Convert code to Stitch")
            ],
            catalogCommands: [],
            localSkills: localSkills
        )
        #expect(grokSections.commands.map(\.name) == ["compact", "deep-research"])
        #expect(grokSections.skills.map(\.name) == ["learn", "stitch-code-to-design", "design-md", "custom-local"])

        let filteredCodex = SkillCatalog.filter(sections: codexSections, query: "emil")
        #expect(filteredCodex.commands.isEmpty)
        #expect(filteredCodex.skills.map(\.name) == ["$emil-animate"])

        let frontMatter = """
        ---
        name: stitch::code-to-design
        description: >-
          Convert frontend code to a Stitch Design.
        ---
        """
        let parsedMeta = SkillCatalog.parseSkillFrontMatter(frontMatter, fallbackName: "fallback")
        #expect(parsedMeta.name == "stitch::code-to-design")
        #expect(parsedMeta.description == "Convert frontend code to a Stitch Design.")

        // 5. Ephemeral CLI slash command classification per provider
        #expect(SkillCatalog.leadingSlashCommandName(in: "/status 他是可以查询的啊") == "status")
        #expect(SkillCatalog.leadingSlashCommandName(in: "/ ") == nil)
        #expect(SkillCatalog.leadingSlashCommandName(in: "普通消息 /status") == nil)
        #expect(SkillCatalog.isEphemeralSlashCommand("/status", for: .codex))
        #expect(SkillCatalog.isEphemeralSlashCommand("/status 他是可以查询的啊", for: .codex))
        #expect(SkillCatalog.isEphemeralSlashCommand("/plan", for: .codex))
        #expect(!SkillCatalog.isEphemeralSlashCommand("/plan 制定方案", for: .agy))
        for cmd in ["usage", "compact", "status", "help", "skills", "mcp", "model", "rename", "clear", "logout"] {
            #expect(SkillCatalog.isEphemeralSlashCommand("/\(cmd)", for: .agy))
        }
        for workflow in ["plan", "grill-me", "goal", "boost", "teamwork", "learn", "browser"] {
            #expect(!SkillCatalog.isEphemeralSlashCommand("/\(workflow)", for: .agy))
        }
        #expect(SkillCatalog.isEphemeralSlashCommand("/context", for: .grok))
        #expect(SkillCatalog.isEphemeralSlashCommand("/session", for: .pi))
        #expect(!SkillCatalog.isEphemeralSlashCommand("/review", for: .codex))
        #expect(!SkillCatalog.isEphemeralSlashCommand("/$emil-animate", for: .codex))
    }

    @Test func grillMeQuestionnaireRecommendedBadgesKeyboardNavigationAndStopLocking() {
        // 1. Recommended option parsing strips marker for display while keeping raw submission intact
        #expect(Questionnaire.parseOption("(Recommended) 热连接驻留") == ParsedOptionDisplay(title: "热连接驻留", isRecommended: true))
        #expect(Questionnaire.parseOption("每轮重启 (Recommended)") == ParsedOptionDisplay(title: "每轮重启", isRecommended: true))
        #expect(Questionnaire.parseOption("（推荐）保留原会话模式") == ParsedOptionDisplay(title: "保留原会话模式", isRecommended: true))
        #expect(Questionnaire.parseOption("普通选项") == ParsedOptionDisplay(title: "普通选项", isRecommended: false))

        let items = [
            QuestionPromptItem(
                question: "连接策略？",
                options: ["(Recommended) 同模式热连接驻留", "每轮关闭重连"]
            ),
            QuestionPromptItem(
                question: "需要重点覆盖的命令？",
                options: ["/plan", "/grill-me"],
                multiSelect: true
            )
        ]

        // 2. Full keyboard interaction: 1-9, arrow navigation, Other + Esc, Return to advance & submit
        var page = 0
        var drafts: [Int: QuestionDraft] = [:]

        // Cannot advance before answering page 0
        #expect(Questionnaire.handleKey(.nextPage, items: items, page: &page, drafts: &drafts, editingOther: false) == .unhandled)
        #expect(page == 0)

        // Press '1' -> selects option 0 ("(Recommended) 同模式热连接驻留")
        #expect(Questionnaire.handleKey(.digit(1), items: items, page: &page, drafts: &drafts, editingOther: false) == .handled)
        // Press Return -> advances to page 1
        #expect(Questionnaire.handleKey(.confirmOrSubmit, items: items, page: &page, drafts: &drafts, editingOther: false) == .handled)
        #expect(page == 1)

        // Left arrow -> back to page 0, Right arrow -> forward to page 1
        #expect(Questionnaire.handleKey(.previousPage, items: items, page: &page, drafts: &drafts, editingOther: false) == .handled)
        #expect(page == 0)
        #expect(Questionnaire.handleKey(.nextPage, items: items, page: &page, drafts: &drafts, editingOther: false) == .handled)
        #expect(page == 1)

        // On page 1 (2 options, multiSelect): press '1', then '3' ("其他") -> focuses custom input
        #expect(Questionnaire.handleKey(.digit(1), items: items, page: &page, drafts: &drafts, editingOther: false) == .handled)
        #expect(Questionnaire.handleKey(.digit(3), items: items, page: &page, drafts: &drafts, editingOther: false) == .focusOther(true))
        // While editingOther is true, digits are ignored by shortcut handler, Esc exits editingOther
        #expect(Questionnaire.handleKey(.digit(2), items: items, page: &page, drafts: &drafts, editingOther: true) == .unhandled)
        #expect(Questionnaire.handleKey(.escape, items: items, page: &page, drafts: &drafts, editingOther: true) == .focusOther(false))

        drafts[1]?.other = "/goal"
        let submitOutcome = Questionnaire.handleKey(.confirmOrSubmit, items: items, page: &page, drafts: &drafts, editingOther: false)
        #expect(submitOutcome == .submit("A1: (Recommended) 同模式热连接驻留\nA2: /plan, /goal"))

        // 3. Stopping or disconnecting immediately locks unanswered questionnaire as superseded/read-only
        let pendingQuestion = QuestionSummarySnapshot(id: "qa-stop", status: .pending, items: items)
        let stoppedTurn = TurnGrouping.build(
            blocks: [.prompt("/grill-me", []), .questionSummary(pendingQuestion), .note("已停止")],
            isSessionRunning: false
        )[0]
        if case let .questionSummary(_, lockedSummary) = stoppedTurn.items.first {
            #expect(!lockedSummary.acceptsAnswers)
            #expect(lockedSummary.superseded)
        } else {
            Issue.record("Expected locked questionSummary after stop note")
        }

        // 4. Slash command workflow hints & /browser Chrome guidance
        let agyWorkflows = SkillCatalog.groupedSections(
            agent: .agy,
            chatCommands: [
                SlashCommandItem(name: "plan", description: "Plan first"),
                SlashCommandItem(name: "grill-me", description: "Interview", inputHint: "<custom topic>"),
                SlashCommandItem(name: "browser", description: "Browse web")
            ],
            catalogCommands: [],
            localSkills: []
        )
        #expect(agyWorkflows.commands[0].inputHint == "<功能或重构目标>")
        #expect(agyWorkflows.commands[0].displayDescription.contains("实施计划"))
        #expect(agyWorkflows.commands[1].inputHint == "<custom topic>")
        let browserCtx = SkillCatalog.activeCommandContext(
            in: "/browser ",
            agent: .agy,
            chatCommands: agyWorkflows.commands.map(\.item),
            catalogCommands: []
        )
        #expect(browserCtx?.showBrowserMCPHint == true)
        #expect(browserCtx?.argumentHint == "<网页或调试目标>")
    }

    @Test func gfmAlertsCarouselMermaidWorkspaceFileLinksAndSubagentSummary() throws {
        // 1. All 5 GFM Alerts (both multi-line and single-line header forms)
        let alertsMarkdown = """
        > [!NOTE] 单行说明内容

        > [!TIP]
        > 使用热连接减少首字延迟

        > [!IMPORTANT]
        > 必须通过 `ds-validate.swift` 校验

        > [!WARNING]
        > 切勿绕过 ACP 调用普通命令

        > [!CAUTION]
        > 高危删除前需确认
        """
        let alertBlocks = MarkdownBlockParser.parse(alertsMarkdown)
        #expect(alertBlocks == [
            .alert(kind: .note, body: "单行说明内容"),
            .alert(kind: .tip, body: "使用热连接减少首字延迟"),
            .alert(kind: .important, body: "必须通过 `ds-validate.swift` 校验"),
            .alert(kind: .warning, body: "切勿绕过 ACP 调用普通命令"),
            .alert(kind: .caution, body: "高危删除前需确认")
        ])

        // 2. 4-backtick Carousel with nested 3-backtick code fences and streaming unclosed state
        let streamingCarousel = """
        ````carousel
        第一页说明
        <!-- slide -->
        ```html
        <!-- slide -->
        <div>内部示例不拆页</div>
        ```
        """
        let partialCarouselBlocks = MarkdownBlockParser.parse(streamingCarousel)
        #expect(partialCarouselBlocks == [
            .carousel(
                slides: [
                    "第一页说明",
                    "```html\n<!-- slide -->\n<div>内部示例不拆页</div>\n```"
                ],
                isClosed: false
            )
        ])

        let closedCarouselBlocks = MarkdownBlockParser.parse(streamingCarousel + "\n````")
        #expect(closedCarouselBlocks == [
            .carousel(
                slides: [
                    "第一页说明",
                    "```html\n<!-- slide -->\n<div>内部示例不拆页</div>\n```"
                ],
                isClosed: true
            )
        ])

        // 3. Mermaid diagram kind recognition
        #expect(CodeBlockView.mermaidDiagramKind(in: "%% comment\nflowchart TD\nA --> B") == "流程图")
        #expect(CodeBlockView.mermaidDiagramKind(in: "sequenceDiagram\nAlice->>Bob: Hi") == "时序图")
        #expect(CodeBlockView.mermaidDiagramKind(in: "stateDiagram-v2\n[*] --> Ready") == "状态图")
        #expect(CodeBlockView.mermaidDiagramKind(in: "erDiagram\nCHAT ||--o{ TURN : has") == "实体关系图")

        // 4. Strict workspace-scoped `file://` line-range validation & symlink escape prevention
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let workspaceDir = tempRoot.appendingPathComponent("workspace")
        let srcDir = workspaceDir.appendingPathComponent("app/Sources")
        let outsideFile = tempRoot.appendingPathComponent("outside-secret.txt")
        let symlinkWorkspace = tempRoot.appendingPathComponent("workspace-link")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let validFile = srcDir.appendingPathComponent("BlockView.swift")
        try "struct BlockView {}\n".write(to: validFile, atomically: true, encoding: .utf8)
        try "secret".write(to: outsideFile, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: symlinkWorkspace, withDestinationURL: workspaceDir)

        // Symlink inside workspace pointing outside must be rejected
        let escapedSymlink = srcDir.appendingPathComponent("escape.swift")
        try FileManager.default.createSymbolicLink(at: escapedSymlink, withDestinationURL: outsideFile)

        // App bundle inside workspace must be rejected
        let appBundleBin = workspaceDir.appendingPathComponent("Demo.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: appBundleBin, withIntermediateDirectories: true)
        let bundleExec = appBundleBin.appendingPathComponent("Demo")
        try "binary".write(to: bundleExec, atomically: true, encoding: .utf8)

        let mdText = """
        请查看 [BlockView.swift](file://\(validFile.path)#L10-L20)、\
        软链接 [BlockView.swift](file://\(symlinkWorkspace.appendingPathComponent("app/Sources/BlockView.swift").path)#L42)、\
        越界软链接 [escape.swift](file://\(escapedSymlink.path)#L1)、\
        外部文件 [outside](file://\(outsideFile.path)) 与应用包 [Demo](file://\(bundleExec.path))。
        """
        let formatted = MarkdownInlineFormatter.attributed(mdText, workspaceRoot: symlinkWorkspace.path)
        let activeURLs = formatted.attributed.runs.compactMap(\.link)
        #expect(activeURLs.count == 2)
        #expect(formatted.fileLinks.count == 2)
        #expect(formatted.fileLinks[0].pillLabel == "BlockView.swift:10–20")
        #expect(formatted.fileLinks[0].copyableReference == "app/Sources/BlockView.swift:10-20")
        #expect(formatted.fileLinks[1].pillLabel == "BlockView.swift:42")
        #expect(formatted.fileLinks[1].copyableReference == "app/Sources/BlockView.swift:42")
        let renderedText = String(formatted.attributed.characters)
        #expect(renderedText.contains("BlockView.swift:10–20"))
        #expect(renderedText.contains("BlockView.swift:42"))

        // Without a workspace root, all `file://` links stay disabled
        let noWorkspace = MarkdownInlineFormatter.attributed(mdText, workspaceRoot: nil)
        #expect(noWorkspace.attributed.runs.compactMap(\.link).isEmpty)

        // 5. Subagent step summary & per-turn browser call counter
        let subagentTool = ToolItem(
            id: "sub-1",
            kind: .other,
            title: "invoke_subagent",
            status: .inProgress,
            rawInputJSON: #"{"TypeName":"research","Role":"Codebase Researcher","Prompt":"Audit ACP"}"#
        )
        #expect(subagentTool.symbolName == "person.2")
        #expect(subagentTool.subagentInfo?.displayTitle == "子 Agent · Codebase Researcher")
        let subGroup = ProcessGroup(
            id: "g-sub",
            steps: [.tool(id: "s1", item: subagentTool)],
            isLiveFrontier: true
        )
        #expect(subGroup.summaryTitle.contains("子 Agent · Codebase Researcher"))

        let browserTool = ToolItem(id: "b1", kind: .mcp, title: "Chrome · 浏览器操作", status: .completed)
        let chat = Conversation("浏览器长页", .agy, [
            .prompt("turn 1", []),
            .tool(browserTool),
            .tool(browserTool),
            .prompt("turn 2", []),
            .tool(browserTool)
        ])
        #expect(chat.currentTurnBrowserCallCount == 1)
    }
}

struct WorkspaceLocationTests {
    @Test func onlyValidLocationsCanOpenAnEditorAndLinksAreRevalidated() throws {
        let manager = FileManager.default
        let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: temp) }
        let root = temp.appendingPathComponent("project")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = temp.appendingPathComponent("external.swift")
        let source = root.appendingPathComponent("示例 #1 ?.swift")
        for file in [source, outside] { try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8) }
        let link = try #require(WorkspaceFileLink.resolveLocation(source.path + ":2", workspaceRoot: root.path))
        #expect(link.startLine == 2 && link.isStillInWorkspace)
        let destination = try #require(link.lineURL(for: .code))
        #expect(destination.scheme == "vscode" && destination.host == "file")
        #expect(destination.query == nil && destination.fragment == nil)
        #expect(destination.path == source.resolvingSymlinksInPath().path + ":2:1")
        let remote = try #require(URL(string: "file://remote.example" + source.absoluteString.dropFirst(7)))
        #expect(WorkspaceFileLink.resolve(url: remote, workspaceRoot: root.path) == nil)
        #expect(WorkspaceFileLink.resolveLocation("../external.swift:1", workspaceRoot: root.path) == nil)
        for invalid in ["0", "-1", "-", "1junk", "4-2", "2147483648", "1C0", "L10C", "3-"] {
            #expect(WorkspaceFileLink.parseLineFragment(invalid).start == nil)
        }
        let range = WorkspaceFileLink.parseLineFragment("L2C8-L10C3")
        #expect(range.start == 2 && range.end == 10)
        try manager.removeItem(at: source)
        try manager.createSymbolicLink(at: source, withDestinationURL: outside)
        #expect(!link.isStillInWorkspace && link.lineURL(for: .code) == nil)
        #expect(WorkspaceFileLink.resolveLocation(source.path + ":1", workspaceRoot: root.path) == nil)
    }
}
