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
        steps.contains {
            if case let .tool(_, item) = $0 {
                return item.status == .failed
            }
            return false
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
        !isLiveFrontier && !hasFailure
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
        var otherToolCount = 0
        var failedCount = 0

        for step in steps {
            guard case let .tool(_, item) = step else { continue }
            if item.status == .failed { failedCount += 1 }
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
        if failedCount > 0 {
            parts.append("\(totalTools) 步操作（\(failedCount) 项失败）")
        } else if isLiveFrontier {
            parts.append("正在执行 \(totalTools) 步操作")
        } else {
            parts.append("已完成 \(totalTools) 步操作")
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

struct ConversationTurn: Equatable, Identifiable, Sendable {
    let id: String
    let prompt: (text: String, files: [String])?
    let items: [TurnRenderItem]
    let isRunning: Bool
    let isWaitingFirstOutput: Bool
    let copyableReply: String?

    static func == (lhs: ConversationTurn, rhs: ConversationTurn) -> Bool {
        lhs.id == rhs.id
            && lhs.prompt?.text == rhs.prompt?.text
            && lhs.prompt?.files == rhs.prompt?.files
            && lhs.items == rhs.items
            && lhs.isRunning == rhs.isRunning
            && lhs.isWaitingFirstOutput == rhs.isWaitingFirstOutput
            && lhs.copyableReply == rhs.copyableReply
    }
}

enum TurnGrouping {
    static func build(blocks: [Block], isSessionRunning: Bool) -> [ConversationTurn] {
        guard !blocks.isEmpty else { return [] }

        struct RawTurn {
            var prompt: (text: String, files: [String])?
            var responseBlocks: [Block] = []
        }

        var rawTurns: [RawTurn] = []
        for block in blocks {
            if case let .prompt(text, files) = block {
                rawTurns.append(RawTurn(prompt: (text, files)))
            } else {
                if rawTurns.isEmpty {
                    rawTurns.append(RawTurn(prompt: nil))
                }
                rawTurns[rawTurns.count - 1].responseBlocks.append(block)
            }
        }

        return rawTurns.enumerated().map { turnIdx, raw in
            let turnID = "turn-\(turnIdx)"
            let isLastTurn = turnIdx == rawTurns.count - 1
            let turnRunning = isLastTurn && isSessionRunning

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

            for (bIdx, block) in raw.responseBlocks.enumerated() {
                let itemID = "\(turnID)-b-\(bIdx)"
                let isTrailingBlock = bIdx == raw.responseBlocks.count - 1
                switch block {
                case .prompt:
                    break
                case let .thought(text):
                    pendingSteps.append(.thought(id: itemID, text: text))
                case let .tool(tool):
                    pendingSteps.append(.tool(id: tool.id.isEmpty ? itemID : "\(turnID)-tool-\(tool.id)-\(bIdx)", item: tool))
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
                case let .questionSummary(summary):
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
}
