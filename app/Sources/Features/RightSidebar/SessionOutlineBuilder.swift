import Foundation
import SololabCore

struct OutlineTurn: Equatable, Identifiable, Sendable {
    enum Activity: Equatable { case permission, running, failure, changed(Int), idle }

    let id: Int
    let title: String
    let activity: Activity

    static func summary(_ prompt: TurnPrompt?) -> String {
        guard let prompt else { return "会话记录" }
        if let line = prompt.text.split(whereSeparator: \.isNewline)
            .first(where: { !$0.allSatisfy(\.isWhitespace) }) {
            return line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let files = prompt.files.isEmpty ? prompt.localPaths : prompt.files
        guard let first = files.first else { return "空白提问" }
        let name = (first as NSString).lastPathComponent
        return files.count > 1 ? "\(name) 等 \(files.count) 个附件" : name
    }
}

struct OutlineAgent: Equatable, Identifiable, Sendable {
    let id: String
    let stepID: String
    let role: String
    let status: ToolStatus
    let detail: String
    var active: Bool { status == .pending || status == .inProgress }
}

struct SessionOutline: Equatable, Sendable {
    var plan: PlanSnapshot?
    var agents: [OutlineAgent] = []
    var turns: [OutlineTurn] = []

    var hasActivity: Bool {
        plan?.entries.contains { $0.status == .inProgress } == true || agents.contains(where: \.active)
    }
}

/// Keep response offsets (including intervening prose) in sync with TurnGrouping.render.
/// Prose content, reasoning and tool output are never retained in the inspector cache.
struct SessionOutlineBuilder {
    struct Source: Equatable, Sendable {
        var edits: [SessionEdit] = []
        var outline = SessionOutline()
    }

    static func build(blocks: [Block], running: Bool, root: String?) -> Source {
        var source = Source()
        var agentIndices: [String: Int] = [:]
        let turns = TurnGrouping.split(blocks)
        for turn in turns {
            let ordinal = turn.prompt == nil ? -1 : source.outline.turns.count
            var paths: Set<String> = []
            var permission = false
            var failed = false
            for (offset, block) in turn.responseBlocks.enumerated() {
                switch block {
                case .pendingDecision: permission = true
                case let .plan(plan):
                    let hasText = plan.markdown?.contains { !$0.isWhitespace } == true
                    source.outline.plan = (plan.entries.isEmpty && !hasText) ? nil : plan
                case let .tool(tool):
                    failed = failed || tool.status == .failed
                    let step = TurnGrouping.toolStepID(turn: turn.id, offset: offset, toolID: tool.id)
                    for var diff in tool.diffs {
                        diff.path = SessionChangesAggregator.path(diff.path, root: root)
                        guard !diff.path.isEmpty else { continue }
                        paths.insert(diff.path)
                        source.edits.append(SessionEdit(turn: ordinal, stepID: step, diff: diff))
                    }
                    guard let info = tool.subagentInfo else { continue }
                    let sub = tool.subagent
                    let key = sub.flatMap { $0.sessionId.isEmpty ? nil : "session:\($0.sessionId)" }
                        ?? (tool.id.isEmpty ? step : "tool:\(tool.id)")
                    let agent = OutlineAgent(
                        id: key, stepID: step, role: info.roleLabel ?? info.displayTitle,
                        status: sub?.status ?? tool.status,
                        detail: sub?.recentSteps.last ?? sub?.currentStep ?? sub?.summary ?? ""
                    )
                    if let index = agentIndices[key] {
                        source.outline.agents[index] = agent
                    } else {
                        agentIndices[key] = source.outline.agents.count
                        source.outline.agents.append(agent)
                    }
                default: break
                }
            }
            guard turn.prompt != nil else { continue }
            let state: OutlineTurn.Activity
            if permission { state = .permission }
            else if running && turn.id == turns.count - 1 { state = .running }
            else if failed { state = .failure }
            else if !paths.isEmpty { state = .changed(paths.count) }
            else { state = .idle }
            source.outline.turns.append(OutlineTurn(id: turn.id, title: OutlineTurn.summary(turn.prompt), activity: state))
        }
        return source
    }
}

struct SessionInspectorSnapshot: Sendable {
    let id = UUID()
    var outline = SessionOutline()
    var changes: [SessionFileChange] = []
    var index = InspectorFileIndex()
}

/// Serialize snapshot work off the UI actor. Unchanged prose revisions share both the diff
/// calculations and the published snapshot identity. Only files with new edits run the LCS.
actor SessionInspectorCache {
    struct Key: Equatable, Sendable {
        let chatID: UUID
        let revision: UInt64
        let count: Int
        let running: Bool
        let root: String?

        @MainActor init(chat: Conversation, root: String?) {
            chatID = chat.id
            revision = chat.streamRevision
            count = chat.blocks.count
            running = chat.running
            self.root = root
        }
    }

    // Compare only fields that can change the inspector. Offsets still count intervening
    // blocks, so an inserted response before a tool always invalidates its scroll anchor.
    private enum Input: Equatable {
        case prompt(Int, String, [String], [String])
        case plan(PlanSnapshot)
        case decision(Int)
        case tool(Int, String, String, ToolStatus, String?, SubagentSnapshot?, [FileDiff])

        init?(index: Int, block: Block) {
            switch block {
            case let .prompt(text, files, paths, _): self = .prompt(index, text, files, paths)
            case let .plan(plan): self = .plan(plan)
            case .pendingDecision: self = .decision(index)
            case let .tool(tool):
                self = .tool(index, tool.id, tool.title, tool.status, tool.rawInputJSON, tool.subagent, tool.diffs)
            default: return nil
            }
        }
    }

    private var input: [Input] = []
    private var lastKey: Key?
    private var source: SessionOutlineBuilder.Source?
    private var snapshot = SessionInspectorSnapshot()

    func read(_ blocks: [Block], key: Key) -> SessionInspectorSnapshot {
        guard key != lastKey, !Task.isCancelled else { return snapshot }
        let sameChat = key.chatID == lastKey?.chatID && key.root == lastKey?.root
        let fields = blocks.enumerated().compactMap { Input(index: $0.offset, block: $0.element) }
        if sameChat, key.running == lastKey?.running, fields == input {
            lastKey = key
            return snapshot
        }
        guard !Task.isCancelled else { return snapshot }
        let next = SessionOutlineBuilder.build(blocks: blocks, running: key.running, root: key.root)
        if !sameChat || next != source {
            let reuse = sameChat && source?.edits == next.edits
            let changes = reuse ? snapshot.changes
                : SessionChangesAggregator.aggregate(next.edits, previous: sameChat ? snapshot.changes : [])
            let index = reuse ? snapshot.index : InspectorFileIndex(changes.map(\.path))
            snapshot = SessionInspectorSnapshot(outline: next.outline, changes: changes, index: index)
            source = next
        }
        input = fields
        lastKey = key
        return snapshot
    }
}
