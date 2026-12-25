import Foundation
import SololabCore

enum ProcessStep: Equatable, Identifiable, Sendable {
    case thought(id: String, text: String)
    case tool(id: String, item: ToolItem)
    case decisionRecord(id: String, receipt: DecisionReceipt)

    var id: String {
        switch self {
        case let .thought(id, _), let .tool(id, _), let .decisionRecord(id, _):
            id
        }
    }
}

struct ProcessGroup: Equatable, Identifiable, Sendable {
    let id: String
    var steps: [ProcessStep]
    var isLiveFrontier: Bool

    var hasFailure: Bool {
        containsTool(with: .failed)
    }

    var hasInterruption: Bool {
        containsTool(with: .interrupted)
    }

    private func containsTool(with status: ToolStatus) -> Bool {
        steps.contains { step in
            guard case let .tool(_, item) = step else { return false }
            return item.status == status
        }
    }

    var hasActiveTool: Bool {
        steps.contains {
            if case let .tool(_, item) = $0 {
                return item.isRunning
            }
            return false
        }
    }

    var shouldAutoCollapse: Bool {
        true
    }

    var toolCount: Int {
        steps.reduce(0) { acc, step in
            if case .tool = step { return acc + 1 }
            return acc
        }
    }

    var thoughtCount: Int {
        steps.reduce(0) { acc, step in
            if case .thought = step { return acc + 1 }
            return acc
        }
    }

    var aggregateDiffStats: (added: Int, removed: Int)? {
        var added = 0
        var removed = 0
        var hasDiff = false
        for step in steps {
            if case let .tool(_, item) = step, let stats = item.diffStats {
                hasDiff = true
                added += stats.added
                removed += stats.removed
            }
        }
        return hasDiff ? (added, removed) : nil
    }

    var summaryTitle: String {
        var readCount = 0
        var editFiles: [String] = []
        var editCount = 0
        var execCount = 0
        var searchCount = 0
        var subagentCount = 0
        var subagentRoles: [String] = []
        var otherToolCount = 0
        var failedCount = 0
        var interruptedCount = 0

        for step in steps {
            guard case let .tool(_, item) = step else { continue }
            if item.status == .failed { failedCount += 1 }
            if item.status == .interrupted { interruptedCount += 1 }
            if let subagent = item.subagentInfo {
                subagentCount += 1
                if let role = subagent.roleLabel, !role.isEmpty, !subagentRoles.contains(role) {
                    subagentRoles.append(role)
                }
                continue
            }
            switch item.kind {
            case .read:
                readCount += 1
            case .edit:
                editCount += 1
                if let name = item.primaryFileName, !editFiles.contains(name) {
                    editFiles.append(name)
                }
            case .execute:
                execCount += 1
            case .search:
                searchCount += 1
            case .mcp, .other:
                otherToolCount += 1
            }
        }

        let totalTools = toolCount
        if totalTools == 0 {
            return isLiveFrontier ? "正在思考…" : "已思考"
        }

        var parts: [String] = []
        var outcomes: [String] = []
        if failedCount > 0 { outcomes.append("\(failedCount) 项失败") }
        if interruptedCount > 0 { outcomes.append("\(interruptedCount) 项已中断") }
        if !outcomes.isEmpty {
            parts.append("\(totalTools) 步操作（\(outcomes.joined(separator: "，"))）")
        } else if isLiveFrontier {
            parts.append("正在执行 \(totalTools) 步操作")
        } else {
            parts.append("已完成 \(totalTools) 步操作")
        }

        if subagentCount > 0 {
            if subagentRoles.count == 1, let role = subagentRoles.first {
                parts.append("子 Agent · \(role)")
            } else {
                parts.append("子 Agent \(subagentCount) 项")
            }
        }
        if readCount > 0 {
            parts.append("读取 \(readCount) 处")
        }
        if editCount > 0 {
            if editFiles.count == 1, let first = editFiles.first {
                parts.append("编辑 \(first)")
            } else {
                parts.append("编辑 \(editCount) 处")
            }
        }
        if execCount > 0 {
            parts.append("命令 \(execCount) 条")
        }
        if searchCount > 0 {
            parts.append("检索 \(searchCount) 次")
        }
        if otherToolCount > 0 && parts.count == 1 {
            parts.append("工具 \(otherToolCount) 项")
        }

        return parts.joined(separator: " · ")
    }
}

enum TurnRenderItem: Equatable, Identifiable, Sendable {
    case processGroup(ProcessGroup)
    case plan(id: String, snapshot: PlanSnapshot)
    case questionSummary(id: String, summary: QuestionSummarySnapshot)
    case media(id: String, payload: MediaPayload)
    case prose(id: String, text: String, isStreaming: Bool)
    case code(id: String, language: String, source: String)
    case pendingDecision(id: String, decision: PendingDecision)
    case note(id: String, text: String)

    var id: String {
        switch self {
        case let .processGroup(group): group.id
        case let .plan(id, _),
             let .questionSummary(id, _),
             let .media(id, _),
             let .prose(id, _, _),
             let .code(id, _, _),
             let .pendingDecision(id, _),
             let .note(id, _):
            id
        }
    }
}

struct TurnPrompt: Equatable, Sendable {
    let text: String
    let files: [String]
    let localPaths: [String]
    var blockIndex: Int = 0
    var cursor: PromptCursor? = nil
}

struct ConversationTurn: Equatable, Identifiable, Sendable {
    let id: String
    let prompt: TurnPrompt?
    let items: [TurnRenderItem]
    let isRunning: Bool
    let isWaitingFirstOutput: Bool
    let copyableReply: String?
}

enum TurnGrouping {
    struct RawTurn: Equatable, Identifiable {
        let id: Int
        let prompt: TurnPrompt?
        var endBlockIndex: Int = 0
        var responseBlocks: [Block] = []
        var followingPrompt: TurnPrompt?
    }

    static func split(_ blocks: [Block]) -> [RawTurn] {
        var rawTurns: [RawTurn] = []
        for (idx, block) in blocks.enumerated() {
            if case let .prompt(text, files, localPaths, cursor) = block {
                let prompt = TurnPrompt(
                    text: text,
                    files: files,
                    localPaths: localPaths,
                    blockIndex: idx,
                    cursor: cursor
                )
                if !rawTurns.isEmpty {
                    rawTurns[rawTurns.count - 1].followingPrompt = prompt
                    rawTurns[rawTurns.count - 1].endBlockIndex = idx
                }
                rawTurns.append(RawTurn(id: rawTurns.count, prompt: prompt, endBlockIndex: idx + 1))
            } else {
                if rawTurns.isEmpty {
                    rawTurns.append(RawTurn(id: rawTurns.count, prompt: nil, endBlockIndex: idx + 1))
                }
                rawTurns[rawTurns.count - 1].responseBlocks.append(block)
                rawTurns[rawTurns.count - 1].endBlockIndex = idx + 1
            }
        }

        return rawTurns
    }

    static func build(blocks: [Block], isSessionRunning: Bool) -> [ConversationTurn] {
        let turns = split(blocks)
        return turns.map { render($0, running: isSessionRunning && $0.id == turns.count - 1) }
    }

    // Some agents repeat ask_question as a numbered Markdown prompt.
    // Require a complete match so explanations and partial streams remain visible.
    private static func repeats(_ questions: [QuestionPromptItem], in text: String) -> Bool {
        var lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !questions.isEmpty else { return false }
        for item in questions {
            guard !item.options.isEmpty, lines.count > item.options.count,
                  lines.first == item.question else { return false }
            for (index, option) in item.options.enumerated() {
                let line = lines[index + 1]
                let numbered = "[\(index + 1)] \(option)"
                guard ["", "- ", "* ", "+ ", "• "].contains(where: { line == $0 + numbered }) else {
                    return false
                }
            }
            lines.removeFirst(item.options.count + 1)
        }
        return lines.isEmpty
    }

    static func toolStepID(turn: Int, offset: Int, toolID: String) -> String {
        toolID.isEmpty ? "turn-\(turn)-b-\(offset)" : "turn-\(turn)-tool-\(toolID)-\(offset)"
    }

    static func render(_ raw: RawTurn, running turnRunning: Bool) -> ConversationTurn {
        let turnID = "turn-\(raw.id)"
        var items: [TurnRenderItem] = []
        var pendingSteps: [ProcessStep] = []
        var groupCounter = 0

        func flushProcessGroup(followedByProseOrEnd: Bool) {
            guard !pendingSteps.isEmpty else { return }
            let groupID = "\(turnID)-proc-\(groupCounter)"
            groupCounter += 1
            let isLive = turnRunning && !followedByProseOrEnd
            items.append(.processGroup(ProcessGroup(
                id: groupID,
                steps: pendingSteps,
                isLiveFrontier: isLive
            )))
            pendingSteps.removeAll(keepingCapacity: true)
        }

        var repeatedProseIndex: Int?
        for (bIdx, block) in raw.responseBlocks.enumerated() {
            let itemID = "\(turnID)-b-\(bIdx)"
            let isTrailingBlock = bIdx == raw.responseBlocks.count - 1
            switch block {
            case .prompt:
                break
            case let .thought(text):
                pendingSteps.append(.thought(id: itemID, text: text))
            case let .tool(tool):
                pendingSteps.append(.tool(id: toolStepID(turn: raw.id, offset: bIdx, toolID: tool.id), item: tool))
            case let .decisionRecord(receipt):
                pendingSteps.append(.decisionRecord(id: itemID, receipt: receipt))
            case let .pendingDecision(decision):
                // Keep preceding process steps live while waiting for user approval.
                flushProcessGroup(followedByProseOrEnd: false)
                items.append(.pendingDecision(id: "\(turnID)-dec-\(decision.token)", decision: decision))
            case let .plan(snapshot):
                // Plans remain visible outside the collapsed process summary.
                let hasLaterProse = raw.responseBlocks[(bIdx + 1)...].contains {
                    if case .prose = $0 { return true }
                    if case .code = $0 { return true }
                    return false
                }
                flushProcessGroup(followedByProseOrEnd: hasLaterProse || !turnRunning)
                let planKey = snapshot.planId.map { "\(turnID)-plan-\($0)" } ?? itemID
                items.append(.plan(id: planKey, snapshot: snapshot))
            case .questionSummary(var summary):
                let next = bIdx + 1
                let abortedAfterQuestion = summary.status == .interrupted
                    || raw.responseBlocks[next...].contains {
                        if case .note = $0 { return true }
                        return false
                    }
                let isLatest = !abortedAfterQuestion && raw.responseBlocks[next...].allSatisfy {
                    switch $0 {
                    case .prose: true
                    default: false
                    }
                }
                let echo = next < raw.responseBlocks.count && {
                    if case let .prose(text) = raw.responseBlocks[next] {
                        return repeats(summary.items, in: text)
                    }
                    return false
                }()
                if echo { repeatedProseIndex = next }
                let hasNoAnswers = summary.items.allSatisfy { $0.answer == nil }
                if isLatest, !summary.items.isEmpty,
                   summary.status != .failed, hasNoAnswers {
                    if let prompt = raw.followingPrompt, prompt.files.isEmpty {
                        let reply = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        Questionnaire.restore(reply, into: &summary.items)
                        if echo, summary.items.count == 1, summary.items[0].answer == nil {
                            let options = summary.items[0].options
                            if let i = options.indices.first(where: { String($0 + 1) == reply || options[$0] == reply }) {
                                summary.items[0].answer = options[i]
                            }
                        }
                    } else if raw.followingPrompt == nil {
                        summary.acceptsAnswers = echo || summary.status == .pending || summary.status == .inProgress
                    }
                }
                summary.superseded = raw.followingPrompt != nil || (abortedAfterQuestion && hasNoAnswers)
                // Interactive Q&A summaries remain visible outside the collapsed process summary.
                let hasLaterProse = raw.responseBlocks[(bIdx + 1)...].contains {
                    if case .prose = $0 { return true }
                    if case .code = $0 { return true }
                    return false
                }
                flushProcessGroup(followedByProseOrEnd: hasLaterProse || !turnRunning)
                let qaKey = summary.id.isEmpty ? itemID : "\(turnID)-qa-\(summary.id)-\(bIdx)"
                items.append(.questionSummary(id: qaKey, summary: summary))
            case let .media(payload):
                flushProcessGroup(followedByProseOrEnd: true)
                items.append(.media(id: itemID, payload: payload))
            case let .prose(text):
                if repeatedProseIndex == bIdx { continue }
                flushProcessGroup(followedByProseOrEnd: true)
                items.append(.prose(id: itemID, text: text, isStreaming: turnRunning && isTrailingBlock))
            case let .code(lang, source):
                flushProcessGroup(followedByProseOrEnd: true)
                items.append(.code(id: itemID, language: lang, source: source))
            case let .note(text):
                flushProcessGroup(followedByProseOrEnd: !turnRunning)
                items.append(.note(id: itemID, text: text))
            }
        }

        flushProcessGroup(followedByProseOrEnd: !turnRunning)

        var replySegments: [String] = []
        for block in raw.responseBlocks {
            switch block {
            case let .prose(text) where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                replySegments.append(text)
            case let .code(lang, src) where !src.isEmpty:
                replySegments.append("```\(lang)\n\(src)\n```")
            default:
                break
            }
        }
        let copyable = replySegments.isEmpty ? nil : replySegments.joined(separator: "\n\n")
        let waitingFirst = turnRunning && raw.responseBlocks.isEmpty && raw.prompt != nil

        return ConversationTurn(
            id: turnID,
            prompt: raw.prompt,
            items: items,
            isRunning: turnRunning,
            isWaitingFirstOutput: waitingFirst,
            copyableReply: copyable
        )
    }
}
