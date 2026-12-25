import Foundation
import Observation
import SololabCore

enum Agent: String, CaseIterable, Sendable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"

    var provider: Provider? {
        switch self {
        case .agy: .antigravity
        case .codex: .codex
        case .grok: .grok
        case .pi: .pi
        }
    }

    init(provider: Provider) {
        switch provider {
        case .antigravity: self = .agy
        case .codex: self = .codex
        case .grok: self = .grok
        case .pi: self = .pi
        }
    }

    static let agyFullAccess = "dangerously-skip-permissions"

    var defaultModel: String { "CLI 默认模型" }
}

enum ProjectFolderTint: String, Codable, CaseIterable, Identifiable, Sendable {
    case gray = "石墨灰"
    case green = "绿色"
    case blue = "蓝色"
    case purple = "紫色"
    case yellow = "黄色"
    case pink = "粉色"
    case red = "红色"
    case orange = "橙色"

    var id: String { rawValue }
}

enum SessionOrigin: Equatable, Sendable {
    case active
    case cliHistory
    case interrupted
}

struct ToolItem: Equatable, Sendable {
    var id: String
    var kind: ToolKind
    var title: String
    var status: ToolStatus
    var locations: [String]
    var diffs: [FileDiff]
    var terminalOutput: String?
    var media: [MediaPayload]
    var subagent: SubagentSnapshot?
    var rawInputJSON: String?
    var rawOutputJSON: String?
    var browserFailure: BrowserFailure?
    var detail: String

    init(
        id: String = "",
        kind: ToolKind = .other,
        title: String,
        status: ToolStatus = .completed,
        locations: [String] = [],
        diffs: [FileDiff] = [],
        terminalOutput: String? = nil,
        media: [MediaPayload] = [],
        subagent: SubagentSnapshot? = nil,
        rawInputJSON: String? = nil,
        rawOutputJSON: String? = nil,
        browserFailure: BrowserFailure? = nil,
        detail: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.status = status
        self.locations = locations
        self.diffs = diffs
        self.terminalOutput = terminalOutput
        self.media = media
        self.subagent = subagent
        self.rawInputJSON = rawInputJSON
        self.rawOutputJSON = rawOutputJSON
        self.browserFailure = browserFailure
        self.detail = detail
    }

    var symbolName: String {
        switch kind {
        case .read: "doc.text"
        case .edit: "pencil.line"
        case .execute: "terminal"
        case .search: "magnifyingglass"
        case .mcp: "puzzlepiece.extension"
        case .other: subagentInfo != nil ? "person.2" : "wrench"
        }
    }

    struct SubagentActivityInfo: Equatable, Sendable {
        let displayTitle: String
        let roleLabel: String?
    }

    struct WebSearchSource: Equatable, Sendable, Identifiable {
        let title: String
        let url: URL
        var id: String { url.absoluteString }
    }

    var subagentInfo: SubagentActivityInfo? {
        if let sub = subagent {
            let cleanTitle = sub.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanRole = sub.role?.trimmingCharacters(in: .whitespacesAndNewlines)
            let roleLabel: String? = {
                if let r = cleanRole, !r.isEmpty { return r }
                if !cleanTitle.isEmpty, cleanTitle != "Agent" { return cleanTitle }
                return nil
            }()
            return SubagentActivityInfo(displayTitle: title, roleLabel: roleLabel)
        }
        let lowerTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parsedObj: [String: Any]? = {
            guard let raw = rawInputJSON?.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: raw) as? [String: Any]
        }()

        if lowerTitle.contains("invoke_subagent")
            || (parsedObj?["TypeName"] != nil && parsedObj?["Role"] != nil) {
            let role = (parsedObj?["Role"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let typeName = (parsedObj?["TypeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (role?.isEmpty == false ? role : typeName)
            if let label, !label.isEmpty {
                return SubagentActivityInfo(displayTitle: "子 Agent · \(label)", roleLabel: label)
            }
            return SubagentActivityInfo(displayTitle: "启动子 Agent", roleLabel: nil)
        }
        if lowerTitle.contains("define_subagent") {
            let name = (parsedObj?["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (name?.isEmpty == false) ? "定义子 Agent · \(name!)" : "定义子 Agent"
            return SubagentActivityInfo(displayTitle: display, roleLabel: name)
        }
        if lowerTitle.contains("send_message") && parsedObj?["Recipient"] != nil {
            return SubagentActivityInfo(displayTitle: "子 Agent 协同通信", roleLabel: nil)
        }
        if lowerTitle.contains("manage_subagents")
            || (parsedObj?["ConversationIds"] != nil && parsedObj?["Action"] != nil) {
            let action = ((parsedObj?["Action"] as? String) ?? "").lowercased()
            let display = action.hasPrefix("kill") ? "结束子 Agent" : "查询子 Agent 状态"
            return SubagentActivityInfo(displayTitle: display, roleLabel: nil)
        }
        if lowerTitle.contains("run_workflow") {
            let desc = (parsedObj?["Description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (desc?.isEmpty == false) ? "多 Agent 工作流 · \(desc!)" : "运行多 Agent 工作流"
            return SubagentActivityInfo(displayTitle: display, roleLabel: desc)
        }
        if lowerTitle.contains("manage_task") && (parsedObj?["Action"] != nil || parsedObj?["TaskId"] != nil) {
            let taskID = (parsedObj?["TaskId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (taskID?.isEmpty == false) ? "后台任务 · \(taskID!)" : "检查后台任务"
            return SubagentActivityInfo(displayTitle: display, roleLabel: nil)
        }
        return nil
    }

    var isRunning: Bool {
        status == .pending || status == .inProgress
    }

    var isBrowserOperation: Bool {
        kind == .mcp && title == "Chrome · 浏览器操作"
    }

    var webSearchSources: [WebSearchSource] {
        guard kind == .search else { return [] }
        var seen = Set<String>()
        var results: [WebSearchSource] = []

        func appendCandidate(rawURL: String, preferredTitle: String?) {
            let trimmed = rawURL
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)\"'`>]}"))
            guard let url = URL(string: trimmed),
                  url.scheme?.lowercased() == "https",
                  let host = url.host, !host.isEmpty else {
                return
            }
            let key = url.absoluteString
            guard seen.insert(key).inserted else { return }
            let cleanTitle = preferredTitle?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (cleanTitle?.isEmpty == false && cleanTitle != key) ? cleanTitle! : host
            results.append(WebSearchSource(title: display, url: url))
        }

        for item in media {
            if let uri = item.uri {
                appendCandidate(rawURL: uri, preferredTitle: item.name)
            }
        }

        func collectFromJSON(_ raw: String?) {
            guard let data = raw?.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else {
                return
            }
            func walk(_ node: Any) {
                if let dict = node as? [String: Any] {
                    let candidateTitle = (dict["title"] as? String)
                        ?? (dict["name"] as? String)
                        ?? (dict["source"] as? String)
                    for urlKey in ["url", "uri", "href", "link"] {
                        if let u = dict[urlKey] as? String {
                            appendCandidate(rawURL: u, preferredTitle: candidateTitle)
                        }
                    }
                    for val in dict.values {
                        walk(val)
                    }
                } else if let arr = node as? [Any] {
                    for elem in arr {
                        walk(elem)
                    }
                } else if let str = node as? String, str.hasPrefix("https://") {
                    appendCandidate(rawURL: str, preferredTitle: nil)
                }
            }
            walk(obj)
        }

        collectFromJSON(rawInputJSON)
        collectFromJSON(rawOutputJSON)

        if !detail.isEmpty,
           let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let ns = detail as NSString
            let matches = detector.matches(in: detail, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                if let url = match.url, url.scheme?.lowercased() == "https" {
                    appendCandidate(rawURL: url.absoluteString, preferredTitle: nil)
                }
            }
        }
        return results
    }

    var hasExpandableContent: Bool {
        if let sub = subagent,
           (!sub.recentSteps.isEmpty || (sub.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)) {
            return true
        }
        return !diffs.isEmpty
            || !(terminalOutput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !media.isEmpty
            || !webSearchSources.isEmpty
            || !(rawInputJSON?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(rawOutputJSON?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !locations.isEmpty
    }

    var primaryFileName: String? {
        if let firstDiff = diffs.first {
            return URL(fileURLWithPath: firstDiff.path).lastPathComponent
        }
        if let firstLoc = locations.first {
            return URL(fileURLWithPath: firstLoc).lastPathComponent
        }
        return nil
    }

    var diffStats: (added: Int, removed: Int)? {
        guard !diffs.isEmpty, diffs.allSatisfy({ $0.oldText != nil }) else { return nil }
        var totalAdded = 0
        var totalRemoved = 0
        for diff in diffs {
            let stats = UnifiedDiffBuilder.lineStats(oldText: diff.oldText, newText: diff.newText)
            totalAdded += stats.added
            totalRemoved += stats.removed
        }
        return (totalAdded, totalRemoved)
    }
}

struct PlanSnapshot: Equatable, Sendable {
    var planId: String?
    var markdown: String?
    var entries: [PlanEntry]

    init(planId: String? = nil, markdown: String? = nil, entries: [PlanEntry] = []) {
        self.planId = planId
        self.markdown = markdown
        self.entries = entries
    }

    var completedCount: Int {
        entries.filter { $0.status == .completed }.count
    }
}

struct DecisionReply: Equatable, Sendable {
    let token: UInt64
    let optionId: String
}

struct PendingDecision: Equatable, Sendable {
    var token: UInt64
    var category: DecisionCategory
    var title: String
    var toolKind: ToolKind
    var toolCallId: String?
    var stepIndex: UInt32
    var batchTotal: UInt32
    var detail: String?
    var diffs: [FileDiff]
    var options: [DecisionChoice]

    init(
        token: UInt64 = 0,
        category: DecisionCategory = .permission,
        title: String,
        toolKind: ToolKind = .other,
        toolCallId: String? = nil,
        stepIndex: UInt32 = 1,
        batchTotal: UInt32 = 1,
        detail: String? = nil,
        diffs: [FileDiff] = [],
        options: [DecisionChoice]
    ) {
        self.token = token
        self.category = category
        self.title = title
        self.toolKind = toolKind
        self.toolCallId = toolCallId
        self.stepIndex = stepIndex
        self.batchTotal = batchTotal
        self.detail = detail
        self.diffs = diffs
        self.options = options
    }

    var choices: [String] {
        options.map(\.label)
    }
}

struct DecisionReceipt: Equatable, Sendable {
    var category: DecisionCategory
    var title: String
    var choice: String?
    var outcome: DecisionOutcomeState

    init(
        category: DecisionCategory = .permission,
        title: String,
        choice: String? = nil,
        outcome: DecisionOutcomeState = .selected
    ) {
        self.category = category
        self.title = title
        self.choice = choice
        self.outcome = outcome
    }
}

struct QuestionSummarySnapshot: Equatable, Sendable {
    var id: String
    var title: String
    var status: ToolStatus
    var items: [QuestionPromptItem]
    // Derived only for rendering. ACP tool state stays unchanged.
    var acceptsAnswers = false
    var superseded = false

    init(
        id: String = "",
        title: String = "交互问答",
        status: ToolStatus = .completed,
        items: [QuestionPromptItem] = []
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.items = items
    }
}

enum Block: Equatable, Sendable {
    case prompt(String, [String], localPaths: [String] = [], cursor: PromptCursor? = nil)
    case thought(String)
    case plan(PlanSnapshot)
    case media(MediaPayload)
    case questionSummary(QuestionSummarySnapshot)
    case tool(ToolItem)
    case prose(String)
    case code(String, String)
    case pendingDecision(PendingDecision)
    case decisionRecord(DecisionReceipt)
    case note(String)

    static func question(_ title: String, _ choices: [String]) -> Block {
        let options = choices.enumerated().map { idx, label in
            DecisionChoice(
                optionId: "\(idx)",
                label: label,
                kind: idx == 0 ? "allow_once" : "reject_once"
            )
        }
        return .pendingDecision(PendingDecision(title: title, options: options))
    }
}

/// Fast line-level diff utility shared by tool stats and unified diff panels.
enum UnifiedDiffBuilder {
    enum LineKind: Equatable, Sendable {
        case context
        case added
        case removed
    }

    struct DiffLine: Equatable, Identifiable, Sendable {
        let id: Int
        let kind: LineKind
        let oldLineNumber: Int?
        let newLineNumber: Int?
        let text: String
    }

    static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" {
            lines.removeLast()
        }
        return lines.map { line in
            line.hasSuffix("\r") ? String(line.dropLast()) : line
        }
    }

    static func lineStats(oldText: String?, newText: String) -> (added: Int, removed: Int) {
        let lines = buildLines(oldText: oldText, newText: newText, contextRadius: nil)
        var added = 0
        var removed = 0
        for line in lines {
            switch line.kind {
            case .added: added += 1
            case .removed: removed += 1
            case .context: break
            }
        }
        return (added, removed)
    }

    static func buildLines(
        oldText: String?,
        newText: String,
        contextRadius: Int? = 3
    ) -> [DiffLine] {
        let newLines = splitLines(newText)
        guard let oldText else {
            // A missing snapshot is a preview, not an empty original file.
            return newLines.enumerated().map { idx, text in
                DiffLine(id: idx, kind: .context, oldLineNumber: nil, newLineNumber: idx + 1, text: text)
            }
        }
        let oldLines = splitLines(oldText)
        if oldLines == newLines {
            return []
        }
        // Large untracked files and full deletions need neither a comparison table
        // nor a second copy of the rows for context filtering.
        if oldLines.isEmpty {
            return newLines.enumerated().map { index, text in
                DiffLine(id: index, kind: .added, oldLineNumber: nil, newLineNumber: index + 1, text: text)
            }
        }
        if newLines.isEmpty {
            return oldLines.enumerated().map { index, text in
                DiffLine(id: index, kind: .removed, oldLineNumber: index + 1, newLineNumber: nil, text: text)
            }
        }

        // Guard LCS table memory on large files (> 600 lines) with prefix/suffix anchor trimming.
        var prefix = 0
        let minCount = min(oldLines.count, newLines.count)
        while prefix < minCount && oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }
        var oldEnd = oldLines.count
        var newEnd = newLines.count
        while oldEnd > prefix && newEnd > prefix && oldLines[oldEnd - 1] == newLines[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }

        let midOld = Array(oldLines[prefix..<oldEnd])
        let midNew = Array(newLines[prefix..<newEnd])
        var raw: [(kind: LineKind, oldNo: Int?, newNo: Int?, text: String)] = []
        raw.reserveCapacity(oldLines.count + newLines.count)

        for i in 0..<prefix {
            raw.append((.context, i + 1, i + 1, oldLines[i]))
        }

        if midOld.count * midNew.count <= 160_000 {
            let m = midOld.count
            let n = midNew.count
            var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
            if m > 0 && n > 0 {
                for i in stride(from: m - 1, through: 0, by: -1) {
                    for j in stride(from: n - 1, through: 0, by: -1) {
                        if midOld[i] == midNew[j] {
                            dp[i][j] = dp[i + 1][j + 1] + 1
                        } else {
                            dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                        }
                    }
                }
            }
            var i = 0, j = 0
            while i < m && j < n {
                if midOld[i] == midNew[j] {
                    raw.append((.context, prefix + i + 1, prefix + j + 1, midOld[i]))
                    i += 1
                    j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] {
                    raw.append((.removed, prefix + i + 1, nil, midOld[i]))
                    i += 1
                } else {
                    raw.append((.added, nil, prefix + j + 1, midNew[j]))
                    j += 1
                }
            }
            while i < m {
                raw.append((.removed, prefix + i + 1, nil, midOld[i]))
                i += 1
            }
            while j < n {
                raw.append((.added, nil, prefix + j + 1, midNew[j]))
                j += 1
            }
        } else {
            for (i, line) in midOld.enumerated() {
                raw.append((.removed, prefix + i + 1, nil, line))
            }
            for (j, line) in midNew.enumerated() {
                raw.append((.added, nil, prefix + j + 1, line))
            }
        }

        let suffixCount = oldLines.count - oldEnd
        for k in 0..<suffixCount {
            raw.append((.context, oldEnd + k + 1, newEnd + k + 1, oldLines[oldEnd + k]))
        }

        guard let radius = contextRadius, !raw.isEmpty else {
            return raw.enumerated().map { idx, item in
                DiffLine(id: idx, kind: item.kind, oldLineNumber: item.oldNo, newLineNumber: item.newNo, text: item.text)
            }
        }

        var keep = Array(repeating: false, count: raw.count)
        for idx in raw.indices where raw[idx].kind != .context {
            let low = max(0, idx - radius)
            let high = min(raw.count - 1, idx + radius)
            for c in low...high { keep[c] = true }
        }

        var result: [DiffLine] = []
        var skipped = false
        for idx in raw.indices {
            if keep[idx] {
                if skipped && !result.isEmpty {
                    result.append(DiffLine(id: result.count, kind: .context, oldLineNumber: nil, newLineNumber: nil, text: "⋯"))
                }
                skipped = false
                let item = raw[idx]
                result.append(DiffLine(id: result.count, kind: item.kind, oldLineNumber: item.oldNo, newLineNumber: item.newNo, text: item.text))
            } else {
                skipped = true
            }
        }
        return result
    }
}

struct WorkspaceProject: Identifiable, Equatable, Sendable, Codable {
    var id: String { name }
    var name: String
    var folderTint: ProjectFolderTint
    var isPinned: Bool
    var path: String
    var directoryMissing: Bool

    init(
        name: String,
        folderTint: ProjectFolderTint = .gray,
        isPinned: Bool = false,
        path: String = "",
        directoryMissing: Bool = false
    ) {
        self.name = name
        self.folderTint = folderTint
        self.isPinned = isPinned
        self.path = path.isEmpty ? "~/Developer/\(name)" : path
        self.directoryMissing = directoryMissing
    }
}

struct EphemeralCommandOutput: Equatable, Sendable {
    var command: String
    var text: String
    var isRunning: Bool
    var isError: Bool = false
}

enum DraftAction {
    case send, enqueue, interject
}

struct PiAttachmentConfirmation: Identifiable {
    let id: UUID
    let connectionID: UUID
    let draft: String
    let files: [String]
    let action: DraftAction
    let review: PiAttachmentReview
}

struct QueuedPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    var files: [String]

    init(id: UUID = UUID(), text: String, files: [String] = []) {
        self.id = id
        self.text = text
        self.files = files
    }

    var summary: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let first = files.first {
            let name = URL(fileURLWithPath: first).lastPathComponent
            return files.count > 1 ? "\(name) 等 \(files.count) 个附件" : name
        }
        return ""
    }
}

@Observable @MainActor final class Conversation: Identifiable {
    let id: UUID
    var project: String?
    var title: String
    var agent: Agent
    var model: String
    var modelId: String?
    var thoughtLevel: String?
    var thoughtLevelName: String?
    var speed: String?
    var speedName: String?
    var modeId: String?
    var modeName: String?
    var origin: SessionOrigin
    var isPinned: Bool
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
    var queuedPrompts: [QueuedPrompt] = []
    var pendingInterjection: QueuedPrompt?
    var localCreationTime: TimeInterval?
    var lastReplyAt: TimeInterval?
    var requestingBrowser = false
    var browserReport: BrowserTurnReport?
    var browserBlankPageWarning = false
    var canFork = false
    var running = false
    var native: NativeSession?
    var pendingInput: (text: String, files: [String])?
    var syncedAt: String?
    var sourceTitle: String?
    var syncing = false
    var syncError: String?
    var isExternallyLocked = false
    var piBranchStatus: PiBranchStatus?
    var piBranchNotice: String?
    var isComposerLocked: Bool { isExternallyLocked || syncError != nil || piBranchStatus != nil }

    func markPiBranchChange() {
        guard agent == .pi, native != nil, piBranchStatus != .snapshot else { return }
        piBranchStatus = .awaitingRecovery
        piBranchNotice = nil
        syncError = nil
        syncedAt = nil
        piCommandRequest = nil
        piCommandScope = nil
        piEnvironment = nil
        availableCommands = []
        contextUsage = nil
    }

    var attachmentCheckID: UUID?
    var attachmentConfirmation: PiAttachmentConfirmation?
    var composerNotice: String?
    var piEnvironment: String?
    var piNotices: [String] = []
    var piCommandScope: String?
    var piCommandRequest: UUID?
    var contextUsage: ContextUsage?
    var availableCommands: [SlashCommandItem] = []
    var commandOutput: EphemeralCommandOutput?
    var modelFallbackPrompt: String?
    var lastDiagnostic: String?
    var usage: [TurnUsage] = []
    var streamRevision: UInt64 = 0
    var hasUnreadReply = false

    var latestReplyPreview: String? {
        for block in blocks.reversed() {
            switch block {
            case .prose(let text):
                let cleaned = text
                    .replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                if !cleaned.isEmpty {
                    return cleaned.count > 120 ? String(cleaned.prefix(120)) + "…" : cleaned
                }
            case .code(_, let source):
                let cleaned = source
                    .split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                if !cleaned.isEmpty {
                    return cleaned.count > 120 ? String(cleaned.prefix(120)) + "…" : cleaned
                }
            case .prompt:
                return nil
            default:
                continue
            }
        }
        return nil
    }

    var contextUsagePercent: Int? {
        guard let ctx = contextUsage, ctx.size > 0 else { return nil }
        return Int(min(100, round(Double(ctx.used) * 100.0 / Double(ctx.size))))
    }

    var hasDraftInput: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty
    }

    var waiting: Bool {
        blocks.contains {
            if case .pendingDecision = $0 { return true }
            return false
        }
    }

    /// Number of Chrome browser operations accumulated in the active (latest) turn.
    var currentTurnBrowserCallCount: Int {
        var count = 0
        for block in blocks.reversed() {
            switch block {
            case .prompt:
                return count
            case let .tool(item) where item.isBrowserOperation:
                count += 1
            default:
                continue
            }
        }
        return count
    }

    @discardableResult
    func enqueueDraft() -> QueuedPrompt? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !files.isEmpty else { return nil }
        let item = QueuedPrompt(text: text, files: files)
        queuedPrompts.append(item)
        draft = ""
        files = []
        return item
    }

    func removeQueuedPrompt(id: UUID) {
        queuedPrompts.removeAll { $0.id == id }
    }

    func loadQueuedPromptForEditing(id: UUID) {
        guard let index = queuedPrompts.firstIndex(where: { $0.id == id }) else { return }
        let item = queuedPrompts.remove(at: index)
        restoreInputToDraft(text: item.text, files: item.files)
    }

    func clearQueuedPrompts() {
        queuedPrompts.removeAll()
    }

    func cancelPendingInterjection(restoreToDraft: Bool = true) {
        guard let item = pendingInterjection else { return }
        pendingInterjection = nil
        if restoreToDraft {
            restoreInputToDraft(text: item.text, files: item.files)
        }
    }

    func restoreInputToDraft(text: String, files: [String]) {
        if !text.isEmpty {
            draft = draft.isEmpty ? text : text + "\n" + draft
        }
        if !files.isEmpty {
            self.files = files + self.files.filter { !files.contains($0) }
        }
    }

    func bumpRevision() {
        streamRevision &+= 1
    }

    init(
        _ title: String,
        _ agent: Agent,
        _ blocks: [Block] = [],
        project: String? = "Sololab",
        model: String? = nil,
        modelId: String? = nil,
        thoughtLevel: String? = nil,
        thoughtLevelName: String? = nil,
        speed: String? = nil,
        speedName: String? = nil,
        modeId: String? = nil,
        modeName: String? = nil,
        origin: SessionOrigin = .active,
        isPinned: Bool = false,
        id: UUID = UUID()
    ) {
        self.id = id
        self.project = project
        self.title = title
        self.agent = agent
        self.model = model ?? agent.defaultModel
        self.modelId = modelId
        self.thoughtLevel = thoughtLevel
        self.thoughtLevelName = thoughtLevelName
        self.speed = speed
        self.speedName = speedName
        self.modeId = modeId
        self.modeName = modeName
        self.origin = origin
        self.isPinned = isPinned
        self.blocks = blocks
    }

    func rememberPiCompaction() {
        guard agent == .pi, let index = blocks.lastIndex(where: {
            if case .prompt = $0 { return true }
            return false
        }), case let .prompt(text, files, paths, cursor) = blocks[index] else { return }
        var updated = cursor ?? PromptCursor()
        updated.piCompacted = true
        blocks[index] = .prompt(text, files, localPaths: paths, cursor: updated)
    }

    func applyCatalogDefaults(
        _ catalog: SessionCatalog,
        preferredModelId: String? = nil,
        preferredThoughtLevel: String? = nil,
        preferredSpeed: String? = nil,
        preferredModeId: String? = nil,
        onlyIfUnset: Bool,
        resetMode: Bool = false
    ) {
        let resolvedModelId = catalog.resolvedDefaultModelId(preferred: preferredModelId)
        if let defaultId = resolvedModelId,
           (!onlyIfUnset || modelId == nil) {
            let defaultName = catalog.models.first { $0.id == defaultId }?.name ?? defaultId
            if !onlyIfUnset || model == agent.defaultModel {
                modelId = defaultId
                model = defaultName
            }
        }
        let effort = catalog.effort(for: modelId, agent: agent)
        // A saved preference can refer to a model that has not been probed yet.
        // Rust validates it against the freshly selected model before sending.
        let pendingOptions = catalog.needsModelProbe(for: modelId, agent: agent)
        let resolvedThoughtLevel: String? = {
            if pendingOptions { return onlyIfUnset ? thoughtLevel ?? preferredThoughtLevel : preferredThoughtLevel }
            if let preferredThoughtLevel,
               effort.levels.contains(where: { $0.value == preferredThoughtLevel }) {
                return preferredThoughtLevel
            }
            return effort.current
        }()
        if !onlyIfUnset || thoughtLevel == nil || !effort.levels.contains(where: { $0.value == thoughtLevel }) {
            thoughtLevel = resolvedThoughtLevel
            thoughtLevelName = effort.levels.first { $0.value == resolvedThoughtLevel }?.name ?? resolvedThoughtLevel
        }
        let speedSpec = catalog.speedOptions(for: modelId)
        let resolvedSpeed: String? = {
            if let preferredSpeed,
               speedSpec.levels.contains(where: { $0.value == preferredSpeed }) {
                return preferredSpeed
            }
            return speedSpec.current
        }()
        if !speedSpec.levels.isEmpty {
            if !onlyIfUnset || speed == nil || !speedSpec.levels.contains(where: { $0.value == speed }) {
                speed = resolvedSpeed
                speedName = speedSpec.levels.first { $0.value == resolvedSpeed }?.name ?? resolvedSpeed
            }
        } else if pendingOptions {
            speed = onlyIfUnset ? speed ?? preferredSpeed : preferredSpeed
            speedName = speed
        } else if !onlyIfUnset {
            speed = nil
            speedName = nil
        }
        if agent == .agy {
            // A model preference refresh must not override a manual permission choice unless explicitly resetting mode.
            if native == nil, blocks.isEmpty, (modeId == nil || resetMode) {
                let configuredMode: String? = {
                    if let preferredModeId, catalog.modes.contains(where: { $0.id == preferredModeId }) {
                        return preferredModeId
                    }
                    return catalog.modes.first(where: { $0.id == Agent.agyFullAccess })?.id ?? catalog.currentModeId
                }()
                if let initialMode = configuredMode {
                    modeId = initialMode
                    modeName = catalog.modes.first { $0.id == initialMode }?.name ?? initialMode
                }
            }
        } else {
            let resolvedModeId: String? = {
                if let preferredModeId, catalog.modes.contains(where: { $0.id == preferredModeId }) {
                    return preferredModeId
                }
                return catalog.currentModeId
            }()
            if let defaultModeId = resolvedModeId,
               (!onlyIfUnset || modeId == nil || !catalog.modes.contains(where: { $0.id == modeId })) {
                modeId = defaultModeId
                modeName = catalog.modes.first { $0.id == defaultModeId }?.name ?? defaultModeId
            }
        }
        if agent != .pi, (!onlyIfUnset || availableCommands.isEmpty), !catalog.availableCommands.isEmpty {
            availableCommands = catalog.availableCommands
        }
    }

    func fallbackToCatalogDefaultModel(_ catalog: SessionCatalog) {
        let fallbackId = catalog.currentModelId ?? catalog.models.first?.id
        if let fallbackId {
            modelId = fallbackId
            model = catalog.models.first { $0.id == fallbackId }?.name ?? fallbackId
            let effort = catalog.effort(for: fallbackId, agent: agent)
            thoughtLevel = effort.current
            thoughtLevelName = effort.levels.first { $0.value == effort.current }?.name ?? effort.current
            let speedSpec = catalog.speedOptions(for: fallbackId)
            speed = speedSpec.current
            speedName = speedSpec.levels.first { $0.value == speedSpec.current }?.name ?? speedSpec.current
        }
        modelFallbackPrompt = nil
    }
}

extension SessionCatalog {
    struct ResolvedModelSelection: Equatable, Sendable {
        let modelId: String
        let modelName: String
        let thoughtLevel: String?
        let thoughtLevelName: String?
    }

    private static let legacyVariantSuffixes: Set<String> = [
        "minimal", "low", "medium", "high", "xhigh", "extra", "max", "off", "none"
    ]

    /// Normalizes both current ACP `configOptions` IDs and legacy V1 combined model names/IDs
    /// (such as `Gemini Neon (High)`, `Gemini Neon (Extra)`, or `gemini-4-neon-high`).
    func resolveAntigravitySelection(
        modelId: String?,
        modelName: String,
        thoughtLevel: String?
    ) -> ResolvedModelSelection? {
        guard !models.isEmpty else { return nil }

        func finalize(_ matched: ModelOption, preferredLevel: String?) -> ResolvedModelSelection {
            let modelEffort = effort(for: matched.id, agent: .agy)
            guard !modelEffort.levels.isEmpty else {
                let keepExisting = (matched.effort == nil && matched.id != currentModelId) ? preferredLevel : nil
                return ResolvedModelSelection(
                    modelId: matched.id,
                    modelName: matched.name,
                    thoughtLevel: keepExisting,
                    thoughtLevelName: keepExisting
                )
            }
            if let candidate = preferredLevel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !candidate.isEmpty {
                let lower = candidate.lowercased()
                let canonicalValue = (lower == "extra") ? "xhigh" : lower
                if let levelChoice = modelEffort.levels.first(where: {
                    $0.value.lowercased() == canonicalValue || $0.name.lowercased() == lower
                }) {
                    return ResolvedModelSelection(
                        modelId: matched.id,
                        modelName: matched.name,
                        thoughtLevel: levelChoice.value,
                        thoughtLevelName: levelChoice.name
                    )
                }
            }
            let fallbackValue = modelEffort.current
            let fallbackName = modelEffort.levels.first { $0.value == fallbackValue }?.name ?? fallbackValue
            return ResolvedModelSelection(
                modelId: matched.id,
                modelName: matched.name,
                thoughtLevel: fallbackValue,
                thoughtLevelName: fallbackName
            )
        }

        // 1. Exact current modelId match
        if let modelId, let direct = models.first(where: { $0.id == modelId }) {
            return finalize(direct, preferredLevel: thoughtLevel)
        }

        // 2. Legacy combined modelId suffix (e.g. `gemini-4-neon-high` -> `gemini-4-neon` + `high`)
        if let modelId, let dash = modelId.lastIndex(of: "-") {
            let suffix = String(modelId[modelId.index(after: dash)...]).lowercased()
            if Self.legacyVariantSuffixes.contains(suffix) {
                let baseId = String(modelId[..<dash])
                if let matched = models.first(where: { $0.id == baseId }) {
                    return finalize(matched, preferredLevel: thoughtLevel ?? suffix)
                }
            }
        }

        // 3. Unique exact display name match
        let trimmedName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let exactMatches = models.filter { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
        if exactMatches.count == 1 {
            return finalize(exactMatches[0], preferredLevel: thoughtLevel)
        }

        // 4. Legacy combined display name (e.g. `Gemini Neon (High)` or `Gemini Neon (Extra)`)
        let (familyName, variant) = ModelMenu.splitVariant(trimmedName)
        if let variant, familyName != "Orchestrator" {
            let familyMatches = models.filter { $0.name.caseInsensitiveCompare(familyName) == .orderedSame }
            if familyMatches.count == 1 {
                return finalize(familyMatches[0], preferredLevel: thoughtLevel ?? variant)
            }
        }

        return nil
    }
    func resolvedDefaultModelId(preferred preferredModelId: String?) -> String? {
        if let preferredModelId,
           models.contains(where: { $0.id == preferredModelId }) {
            return preferredModelId
        }
        return currentModelId
    }

    func supportsAnyThoughtLevel(agent: Agent) -> Bool {
        if !thoughtLevels.isEmpty { return true }
        return models.contains { !effort(for: $0.id, agent: agent).levels.isEmpty }
    }

    func supportsAnySpeed() -> Bool {
        if speeds.count > 1 { return true }
        return models.contains { ($0.speed?.levels.count ?? 0) > 1 }
    }

    func usesModelPanel(for agent: Agent) -> Bool { agent == .pi || models.count > 8 }

    func needsModelProbe(for id: String?, agent: Agent) -> Bool {
        guard usesModelPanel(for: agent), let model = models.first(where: { $0.id == id }) else { return false }
        return model.effort == nil && model.id != currentModelId
    }

    func speedOptions(for id: String?) -> ModelEffort {
        if let model = models.first(where: { $0.id == id }), let perModel = model.speed {
            return perModel
        }
        if let id, id != currentModelId, models.count > 8 {
            return ModelEffort(current: nil, levels: [])
        }
        return ModelEffort(current: currentSpeed, levels: speeds)
    }

    static func isNonDefaultSpeed(_ value: String?) -> Bool {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        return raw != "off" && raw != "standard"
    }

    func effort(for id: String?, agent: Agent) -> ModelEffort {
        if let effort = models.first(where: { $0.id == id })?.effort { return effort }
        // A partial catalog only describes its active model.
        if agent == .agy || usesModelPanel(for: agent), let id, id != currentModelId {
            return ModelEffort(current: nil, levels: [])
        }
        return ModelEffort(current: currentThoughtLevel, levels: thoughtLevels)
    }
}
