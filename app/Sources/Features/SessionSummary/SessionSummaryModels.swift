import Foundation
import SololabCore

enum SessionSummaryAvailability {
    @MainActor
    static func canOpen(for chat: Conversation) -> Bool {
        !chat.blocks.isEmpty || chat.native != nil || chat.running || chat.syncing
    }
}

extension WorkbenchStore {
    func resolvedWorkspacePath(for chat: Conversation) -> String? {
        if let project = chat.project,
           let folder = workspaceProjects.first(where: { $0.name == project }),
           !folder.path.isEmpty {
            return (folder.path as NSString).expandingTildeInPath
        }
        if let cwd = chat.native?.cwd, !cwd.isEmpty {
            return (cwd as NSString).expandingTildeInPath
        }
        return nil
    }
}

struct GitRepositoryStatus: Equatable, Sendable {
    var branchName: String
    var isDetachedHead: Bool
    var dirtyFileCount: Int
    var aheadCount: Int
    var behindCount: Int

    var pillLabel: String {
        var parts: [String] = [isDetachedHead ? "HEAD @ \(branchName)" : branchName]
        if dirtyFileCount > 0 {
            parts.append("\(dirtyFileCount) 改动")
        }
        var syncMarks: [String] = []
        if aheadCount > 0 { syncMarks.append("↑\(aheadCount)") }
        if behindCount > 0 { syncMarks.append("↓\(behindCount)") }
        if !syncMarks.isEmpty {
            parts.append(syncMarks.joined(separator: " "))
        }
        let joined = parts.joined(separator: " · ")
        if joined.count <= 30 {
            return joined
        }
        return String(joined.prefix(29)) + "…"
    }

    var detailTooltip: String {
        var lines: [String] = [
            isDetachedHead ? "分离头指针：\(branchName)" : "当前分支：\(branchName)"
        ]
        if dirtyFileCount > 0 {
            lines.append("未提交改动：\(dirtyFileCount) 项")
        } else {
            lines.append("工作区干净")
        }
        if aheadCount > 0 || behindCount > 0 {
            lines.append("与上游差异：领先 \(aheadCount) / 落后 \(behindCount)")
        }
        return lines.joined(separator: "\n")
    }
}

enum GitWorkspaceState: Equatable, Sendable {
    case noWorkspace
    case directoryMissing
    case loading
    case notARepository
    case repository(GitRepositoryStatus)
    case unavailable(String)
}

struct SessionWorkspaceSummary: Equatable, Sendable {
    var projectName: String?
    var fullPath: String?
    var abbreviatedPath: String?
    var directoryMissing: Bool
    var gitState: GitWorkspaceState

    var displayTitle: String {
        if let projectName, !projectName.isEmpty {
            return projectName
        }
        if let fullPath, !fullPath.isEmpty {
            return URL(fileURLWithPath: fullPath).lastPathComponent
        }
        return "独立对话"
    }

    static func abbreviateHomePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if expanded == home { return "~" }
        if expanded.hasPrefix(home + "/") {
            return "~" + String(expanded.dropFirst(home.count))
        }
        return expanded
    }
}

struct SessionUsageSummary: Equatable, Sendable {
    var turnCount: Int
    var recordedCalls: Int
    var hasTokenData: Bool
    var totalTokensText: String
    var inputTokensText: String
    var cachedReadTokensText: String
    var outputTokensText: String
    var thoughtTokensText: String?
    var costText: String
    var isCostEstimated: Bool
    var contextUsage: ContextUsage?
    var contextPercent: Int?

    @MainActor
    static func build(chat: Conversation, persistedSamples: [UsageSample] = []) -> SessionUsageSummary {
        let turns = TurnGrouping.split(chat.blocks)
        let turnCount = turns.count

        let chatID = chat.id.uuidString
        let nativeID = chat.native?.sessionId

        var effectiveTurns: [TurnUsage] = chat.usage
        if effectiveTurns.isEmpty, !persistedSamples.isEmpty {
            let matching = persistedSamples.filter { sample in
                guard sample.agent == chat.agent, let session = sample.session else { return false }
                return session == chatID || (nativeID != nil && session == nativeID)
            }
            effectiveTurns = matching.map(\.turn)
        }

        var totals = UsageTotals()
        for turn in effectiveTurns {
            let modelName = turn.model ?? chat.model
            let estimate = ModelPrice.lookup(modelName)?.estimateUSD(for: turn)
            let sample = UsageSample(agent: chat.agent, turn: turn, session: chatID)
            totals.add(sample, estimate: estimate)
        }

        let thoughtText: String? = {
            guard let thought = totals[.thought], thought > 0 else { return nil }
            return UsageFormat.value(totals, .thought)
        }()

        return SessionUsageSummary(
            turnCount: turnCount,
            recordedCalls: totals.calls,
            hasTokenData: totals.calls > 0 && (totals.reported > 0 || totals[.input] != nil || totals[.output] != nil),
            totalTokensText: UsageFormat.value(totals, .total),
            inputTokensText: UsageFormat.value(totals, .input),
            cachedReadTokensText: UsageFormat.value(totals, .cached),
            outputTokensText: UsageFormat.value(totals, .output),
            thoughtTokensText: thoughtText,
            costText: UsageFormat.cost(totals),
            isCostEstimated: totals.estimatedUSD != nil && totals.billedCalls < totals.pricedCalls,
            contextUsage: chat.contextUsage,
            contextPercent: chat.contextUsagePercent
        )
    }
}

struct SessionRuntimeStatus: Equatable, Sendable {
    var label: String
    var isWarning: Bool
    var isFullAccessMode: Bool

    @MainActor
    static func resolve(for chat: Conversation) -> SessionRuntimeStatus {
        let fullAccess = chat.modeId == "dangerously-skip-permissions"
            || chat.modeId == "agent-full-access"
            || (chat.modeName?.contains("完全访问") == true)
            || (chat.modeName?.caseInsensitiveCompare("Full access") == .orderedSame)
        if chat.waiting {
            return SessionRuntimeStatus(label: "等待审批", isWarning: true, isFullAccessMode: fullAccess)
        }
        if chat.running {
            return SessionRuntimeStatus(label: "运行中", isWarning: false, isFullAccessMode: fullAccess)
        }
        if chat.syncing {
            return SessionRuntimeStatus(label: "同步中", isWarning: false, isFullAccessMode: fullAccess)
        }
        if chat.isExternallyLocked {
            return SessionRuntimeStatus(label: "外部占用", isWarning: true, isFullAccessMode: fullAccess)
        }
        if chat.syncError != nil {
            return SessionRuntimeStatus(label: "同步失败", isWarning: true, isFullAccessMode: fullAccess)
        }
        if chat.origin == .interrupted {
            return SessionRuntimeStatus(label: "已中断", isWarning: true, isFullAccessMode: fullAccess)
        }
        return SessionRuntimeStatus(label: "已就绪", isWarning: false, isFullAccessMode: fullAccess)
    }
}

struct ProcessIdentity: Hashable, Sendable {
    let pid: pid_t
    /// Process start timestamp in milliseconds since UNIX epoch (prevents PID reuse collisions).
    let startTimeMillis: Int64

    init(pid: pid_t, startTime: TimeInterval) {
        self.pid = pid
        self.startTimeMillis = Int64((startTime * 1000.0).rounded())
    }

    init(pid: pid_t, startTimeMillis: Int64) {
        self.pid = pid
        self.startTimeMillis = startTimeMillis
    }

    var startTime: TimeInterval {
        TimeInterval(startTimeMillis) / 1000.0
    }
}

enum ProcessStopState: Equatable, Sendable {
    case running
    case stopping
    case failed(String)
}

struct ManagedBackgroundProcess: Identifiable, Equatable, Sendable {
    let id: String
    let rootIdentity: ProcessIdentity
    let memberIdentities: [ProcessIdentity]
    let pgid: pid_t
    let displayCommand: String
    let childSummary: String?
    let fullCommandLine: String
    let workingDirectory: String
    let listeningPorts: [UInt16]
    let startedAt: Date
    let childCount: Int
    var stopState: ProcessStopState
    var acpTaskID: String? = nil

    var primaryPort: UInt16? {
        listeningPorts.first
    }

    var primaryLocalURL: URL? {
        guard let port = primaryPort else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    func formattedUptime(now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        if seconds < 60 {
            return "\(seconds)s"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes > 0 ? "\(hours)h \(remMinutes)m" : "\(hours)h"
    }

    var detailTooltip: String {
        var lines: [String] = [fullCommandLine]
        if rootIdentity.pid > 0 {
            lines.append("PID：\(rootIdentity.pid)（共 \(memberIdentities.count) 个进程）")
        }
        if acpTaskID != nil {
            lines.append("支持 ACP 协议级停止（进程组清理兜底）")
        }
        if !listeningPorts.isEmpty {
            let portsText = listeningPorts.map { ":\($0)" }.joined(separator: ", ")
            lines.append("监听端口：\(portsText)")
        }
        if !workingDirectory.isEmpty {
            lines.append("目录：\(SessionWorkspaceSummary.abbreviateHomePath(workingDirectory))")
        }
        return lines.joined(separator: "\n")
    }
}

struct ExecutedCommandRecord: Equatable, Sendable {
    let toolCallId: String
    let rawCommand: String
    let tokens: [String]
    let isRunning: Bool

    static func extract(from blocks: [Block]) -> [ExecutedCommandRecord] {
        var records: [ExecutedCommandRecord] = []
        for block in blocks {
            guard case let .tool(item) = block, item.kind == .execute else { continue }
            let raw = extractCommandString(from: item)
            guard !raw.isEmpty else { continue }
            let tokens = tokenizeCommand(raw)
            guard !tokens.isEmpty else { continue }
            records.append(ExecutedCommandRecord(
                toolCallId: item.id,
                rawCommand: raw,
                tokens: tokens,
                isRunning: item.isRunning
            ))
        }
        return records
    }

    static func extractCommandString(from item: ToolItem) -> String {
        if let rawJSON = item.rawInputJSON,
           let data = rawJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["CommandLine", "command", "cmd", "script", "shellCommand", "input"] {
                if let str = obj[key] as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                } else if let arr = obj[key] as? [String], !arr.isEmpty {
                    let joined = arr.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { return joined }
                }
            }
        }
        var title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["执行 ", "运行 ", "Run ", "Execute ", "$ "] {
            if title.hasPrefix(prefix) {
                title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return title
    }

    static func tokenizeCommand(_ raw: String) -> [String] {
        let stripped = unwrapShellCommand(raw)
        var tokens: [String] = []
        var current = ""
        var quote: Character?

        for ch in stripped {
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }

        // Drop leading env assignments, wrappers (nohup, env, sudo), and shell control segments.
        var cleaned: [String] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let lower = token.lowercased()
            if token == "&&" || token == ";" || token == "||" {
                // Keep tokens from later sub-commands too (e.g., `cd web && pnpm dev`)
                index += 1
                continue
            }
            if lower == "cd", index + 1 < tokens.count {
                index += 2
                continue
            }
            if lower == "nohup" || lower == "env" || lower == "exec" || lower == "setsid" {
                index += 1
                continue
            }
            if token.contains("=") && !token.hasPrefix("-") && cleaned.isEmpty {
                index += 1
                continue
            }
            if token == "&" || token.hasPrefix(">") || token.hasPrefix("2>") || token == "2>&1" {
                index += 1
                continue
            }
            let normalized = URL(fileURLWithPath: token).lastPathComponent.lowercased()
            cleaned.append(normalized.isEmpty ? lower : normalized)
            index += 1
        }
        return cleaned
    }

    static func unwrapShellCommand(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let shellPrefixes = ["/bin/zsh", "zsh", "/bin/bash", "bash", "/bin/sh", "sh"]
        for shell in shellPrefixes {
            for flag in [" -lc ", " -c ", " -ic "] {
                let prefix = shell + flag
                if trimmed.hasPrefix(prefix) {
                    var inner = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if (inner.hasPrefix("\"") && inner.hasSuffix("\"")) || (inner.hasPrefix("'") && inner.hasSuffix("'")) {
                        inner = String(inner.dropFirst().dropLast())
                    }
                    return inner
                }
            }
        }
        return trimmed
    }
}
