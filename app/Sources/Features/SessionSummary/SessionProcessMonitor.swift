import Darwin
import Foundation

struct RawProcessInfo: Equatable, Sendable {
    let pid: pid_t
    let ppid: pid_t
    let pgid: pid_t
    let uid: uid_t
    let startTime: TimeInterval
    let executableName: String
    let arguments: [String]
    let cwd: String?
    let listeningPorts: [UInt16]

    var identity: ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: startTime)
    }

    var fullCommandLine: String {
        if !arguments.isEmpty {
            return arguments.joined(separator: " ")
        }
        return executableName
    }
}

struct TrackedProcessEntry: Equatable, Sendable {
    let identity: ProcessIdentity
    let recordedCommand: String
    let recordedAt: Date
}

enum ProcessStopResult: Equatable, Sendable {
    case stopped
    case failed(String)
}

/// Pure matching, folding, and isolation engine decoupled from OS syscalls for deterministic unit testing.
enum SessionProcessMatcher {
    private static let excludedBinaries: Set<String> = [
        "sololab",
        "agy",
        "codex",
        "codex-acp",
        "grok",
        "pi",
        "pi-acp",
        "git",
        "ssh",
        "ssh-agent",
        "launchd"
    ]

    private static let shellWrappers: Set<String> = [
        "sh", "zsh", "bash", "dash", "fish", "env", "nohup", "setsid", "timeout"
    ]

    private static let packageRunners: Set<String> = [
        "pnpm", "npm", "yarn", "bun", "npx", "pnpx", "corepack", "turbo", "nx"
    ]

    private static let jsDevRuntimes: Set<String> = [
        "node", "vite", "next", "next-server", "nuxt", "astro", "webpack", "esbuild",
        "rspack", "rsbuild", "parcel", "remix", "storybook", "turbopack", "react-scripts",
        "tsx", "ts-node", "nodemon", "deno", "bun"
    ]

    private static let devRuntimeIndicators: Set<String> = jsDevRuntimes.union([
        "uvicorn", "gunicorn", "flask", "django",
        "python", "python3", "ruby", "rails", "go", "air", "cargo", "swift", "java", "gradle", "mvn"
    ])

    static func canonicalPath(_ path: String?) -> String? {
        guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let expanded = (raw as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func isPath(_ candidate: String?, insideWorkspace workspaceCanonical: String) -> Bool {
        guard let candidateCanonical = canonicalPath(candidate) else { return false }
        if candidateCanonical == workspaceCanonical { return true }
        let prefix = workspaceCanonical.hasSuffix("/") ? workspaceCanonical : workspaceCanonical + "/"
        return candidateCanonical.hasPrefix(prefix)
    }

    static func isExcluded(_ proc: RawProcessInfo, selfPID: pid_t, currentUID: uid_t) -> Bool {
        if proc.uid != currentUID { return true }
        if proc.pid <= 1 || proc.pid == selfPID { return true }

        let execLower = proc.executableName.lowercased()
        if excludedBinaries.contains(execLower) { return true }

        // Exclude Node-wrapped ACP adapters such as `node .../codex-acp` or `node .../pi-acp`.
        if execLower == "node" || execLower == "bun" || execLower == "deno" {
            let joined = proc.arguments.joined(separator: " ").lowercased()
            if joined.contains("codex-acp") || joined.contains("pi-acp") || joined.contains("agy acp") {
                return true
            }
        }
        return false
    }

    /// Returns true if a live process plausibly originates from one of the conversation's executed commands.
    static func matchesExecutedCommands(_ proc: RawProcessInfo, commands: [ExecutedCommandRecord]) -> Bool {
        guard !commands.isEmpty else { return false }
        let execLower = proc.executableName.lowercased()
        let argTokens = Set(proc.arguments.flatMap { arg -> [String] in
            let lower = arg.lowercased()
            let base = URL(fileURLWithPath: arg).lastPathComponent.lowercased()
            return base.isEmpty ? [lower] : [lower, base]
        })

        for record in commands {
            guard let primary = record.tokens.first else { continue }

            // Direct executable or primary script token match (e.g. `pnpm dev`, `python3 -m http.server`)
            if execLower == primary || argTokens.contains(primary) {
                if record.tokens.count == 1 {
                    return true
                }
                let secondaryTokens = record.tokens.dropFirst().filter { !$0.hasPrefix("-") && $0.count >= 2 }
                if secondaryTokens.isEmpty || secondaryTokens.contains(where: { argTokens.contains($0) }) {
                    return true
                }
            }

            // JS/TS package manager dev scripts often spawn `node .../vite` or `next-server` after `pnpm` exits or delegates.
            if packageRunners.contains(primary) {
                let isDevLikeScript = record.tokens.contains { token in
                    ["dev", "start", "serve", "preview", "watch", "storybook"].contains(token)
                }
                if isDevLikeScript && jsDevRuntimes.contains(execLower) {
                    return true
                }
            }

            // Explicit mention of dev runtime token anywhere in command (e.g. `npx vite`, `uv run uvicorn`)
            for token in record.tokens where devRuntimeIndicators.contains(token) {
                if execLower == token || argTokens.contains(token) {
                    return true
                }
            }
        }
        return false
    }

    /// Identifies newly spawned processes belonging strictly to the active conversation turn.
    static func discoverNewlyOwnedProcesses(
        in snapshot: [RawProcessInfo],
        workspaceDirectory: String?,
        baseline: Set<ProcessIdentity>,
        alreadyOwnedByChat: Set<ProcessIdentity>,
        ownedByOtherChats: Set<ProcessIdentity>,
        commands: [ExecutedCommandRecord],
        turnStartedAt: TimeInterval?,
        selfPID: pid_t,
        currentUID: uid_t
    ) -> [RawProcessInfo] {
        guard let workspaceCanonical = canonicalPath(workspaceDirectory) else { return [] }
        let eligible = snapshot.filter { !isExcluded($0, selfPID: selfPID, currentUID: currentUID) }
        let byPID = Dictionary(uniqueKeysWithValues: eligible.map { ($0.pid, $0) })

        var ownedPIDs = Set(eligible.filter { alreadyOwnedByChat.contains($0.identity) }.map(\.pid))
        var discovered: [RawProcessInfo] = []

        for proc in eligible {
            let identity = proc.identity
            if baseline.contains(identity) || ownedByOtherChats.contains(identity) || alreadyOwnedByChat.contains(identity) {
                continue
            }
            if isAncestorInSet(proc: proc, targetPIDs: ownedPIDs, byPID: byPID) {
                discovered.append(proc)
                ownedPIDs.insert(proc.pid)
                continue
            }
            guard isPath(proc.cwd, insideWorkspace: workspaceCanonical) else { continue }
            if let turnStartedAt, proc.startTime < turnStartedAt - 1.5 {
                continue
            }

            let commandMatch = matchesExecutedCommands(proc, commands: commands)
            let isNewlySpawnedDuringExecuteTurn = turnStartedAt != nil
                && !commands.isEmpty
                && (devRuntimeIndicators.contains(proc.executableName.lowercased())
                    || packageRunners.contains(proc.executableName.lowercased())
                    || !proc.listeningPorts.isEmpty)

            if commandMatch || isNewlySpawnedDuringExecuteTurn {
                discovered.append(proc)
                ownedPIDs.insert(proc.pid)
            }
        }

        // Pull in any direct descendants of newly discovered roots (e.g., pnpm -> sh -> vite).
        var changed = true
        while changed {
            changed = false
            for proc in eligible {
                guard !ownedPIDs.contains(proc.pid),
                      !baseline.contains(proc.identity),
                      !ownedByOtherChats.contains(proc.identity) else { continue }
                if ownedPIDs.contains(proc.ppid) {
                    discovered.append(proc)
                    ownedPIDs.insert(proc.pid)
                    changed = true
                }
            }
        }

        return discovered
    }

    /// Strict fallback matching after app restart when the in-memory ledger has no record yet.
    /// Requires workspace match + conversation time window + explicit command match + no cross-chat claim.
    static func fallbackMatchAfterRestart(
        in snapshot: [RawProcessInfo],
        workspaceDirectory: String?,
        commands: [ExecutedCommandRecord],
        conversationWindowStart: TimeInterval?,
        conversationWindowEnd: TimeInterval?,
        ownedByOtherChats: Set<ProcessIdentity>,
        selfPID: pid_t,
        currentUID: uid_t
    ) -> [RawProcessInfo] {
        guard let workspaceCanonical = canonicalPath(workspaceDirectory),
              !commands.isEmpty else {
            return []
        }

        let eligible = snapshot.filter { !isExcluded($0, selfPID: selfPID, currentUID: currentUID) }
        var matchedPIDs = Set<pid_t>()
        var matched: [RawProcessInfo] = []

        for proc in eligible {
            guard !ownedByOtherChats.contains(proc.identity) else { continue }
            guard isPath(proc.cwd, insideWorkspace: workspaceCanonical) else { continue }
            if let start = conversationWindowStart, proc.startTime < start - 5.0 {
                continue
            }
            if let end = conversationWindowEnd, proc.startTime > end + 15.0 {
                continue
            }
            guard matchesExecutedCommands(proc, commands: commands) else { continue }
            matched.append(proc)
            matchedPIDs.insert(proc.pid)
        }

        // Include direct descendants of matched roots.
        var changed = true
        while changed {
            changed = false
            for proc in eligible where !matchedPIDs.contains(proc.pid) && !ownedByOtherChats.contains(proc.identity) {
                if matchedPIDs.contains(proc.ppid) {
                    matched.append(proc)
                    matchedPIDs.insert(proc.pid)
                    changed = true
                }
            }
        }

        return matched
    }

    /// Folds parent-child chains (e.g., `pnpm dev` -> `sh -c vite` -> `node vite`) into one row per root tree.
    static func foldSubtrees(
        matched: [RawProcessInfo],
        allSnapshot: [RawProcessInfo],
        stopStates: [String: ProcessStopState],
        selfPID: pid_t,
        currentUID: uid_t
    ) -> [ManagedBackgroundProcess] {
        guard !matched.isEmpty else { return [] }

        let eligibleAll = allSnapshot.filter { !isExcluded($0, selfPID: selfPID, currentUID: currentUID) }
        var includedByPID = Dictionary(uniqueKeysWithValues: matched.map { ($0.pid, $0) })

        // Ensure live descendants of matched processes are always included so stopping terminates the whole tree.
        var expanded = true
        while expanded {
            expanded = false
            for proc in eligibleAll where includedByPID[proc.pid] == nil {
                if includedByPID[proc.ppid] != nil {
                    includedByPID[proc.pid] = proc
                    expanded = true
                }
            }
        }

        var childrenByPPID: [pid_t: [RawProcessInfo]] = [:]
        var roots: [RawProcessInfo] = []
        for proc in includedByPID.values {
            if includedByPID[proc.ppid] != nil && proc.ppid != proc.pid {
                childrenByPPID[proc.ppid, default: []].append(proc)
            } else {
                roots.append(proc)
            }
        }

        roots.sort { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.pid < rhs.pid
        }

        var result: [ManagedBackgroundProcess] = []
        for root in roots {
            var members: [RawProcessInfo] = []
            var queue: [RawProcessInfo] = [root]
            var visited = Set<pid_t>()

            while !queue.isEmpty {
                let current = queue.removeFirst()
                guard visited.insert(current.pid).inserted else { continue }
                members.append(current)
                let kids = (childrenByPPID[current.pid] ?? []).sorted { $0.pid < $1.pid }
                queue.append(contentsOf: kids)
            }

            // Skip bare shell wrapper if it has no children and no listening ports.
            if members.count == 1,
               shellWrappers.contains(root.executableName.lowercased()),
               root.listeningPorts.isEmpty {
                continue
            }

            let ports = Array(Set(members.flatMap(\.listeningPorts))).sorted()
            let display = summarizeRootCommand(root: root, descendants: Array(members.dropFirst()))
            let id = "\(root.identity.pid)-\(root.identity.startTimeMillis)"
            let cwd = root.cwd ?? members.compactMap(\.cwd).first ?? ""

            result.append(ManagedBackgroundProcess(
                id: id,
                rootIdentity: root.identity,
                memberIdentities: members.map(\.identity),
                pgid: root.pgid,
                displayCommand: display.primary,
                childSummary: display.child,
                fullCommandLine: root.fullCommandLine,
                workingDirectory: cwd,
                listeningPorts: ports,
                startedAt: Date(timeIntervalSince1970: root.startTime),
                childCount: max(0, members.count - 1),
                stopState: stopStates[id] ?? .running
            ))
        }

        return result
    }

    private static func isAncestorInSet(
        proc: RawProcessInfo,
        targetPIDs: Set<pid_t>,
        byPID: [pid_t: RawProcessInfo]
    ) -> Bool {
        var currentPPID = proc.ppid
        var depth = 0
        while currentPPID > 1 && depth < 16 {
            if targetPIDs.contains(currentPPID) {
                return true
            }
            guard let parent = byPID[currentPPID] else { break }
            currentPPID = parent.ppid
            depth += 1
        }
        return false
    }

    private static func summarizeRootCommand(
        root: RawProcessInfo,
        descendants: [RawProcessInfo]
    ) -> (primary: String, child: String?) {
        let primary = friendlyCommand(for: root)
        let primaryLower = primary.lowercased()

        let meaningfulChild = descendants.first { proc in
            let exec = proc.executableName.lowercased()
            return !shellWrappers.contains(exec)
                && !packageRunners.contains(exec)
                && (devRuntimeIndicators.contains(exec) || !proc.listeningPorts.isEmpty)
        }

        guard let child = meaningfulChild else {
            return (primary, nil)
        }
        let childLabel = friendlyServerTag(for: child)
        if childLabel.isEmpty || primaryLower.contains(childLabel.lowercased()) {
            return (primary, nil)
        }
        return (primary, childLabel)
    }

    static func friendlyCommand(for proc: RawProcessInfo) -> String {
        let rawLine = proc.fullCommandLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawLine.isEmpty else { return proc.executableName }

        let unwrapped = ExecutedCommandRecord.unwrapShellCommand(rawLine)
        let parts = unwrapped.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = parts.first else { return proc.executableName }

        let firstName = URL(fileURLWithPath: first).lastPathComponent
        let lowerFirst = firstName.lowercased()

        if (lowerFirst == "node" || lowerFirst == "bun" || lowerFirst == "deno"), parts.count >= 2 {
            let scriptName = URL(fileURLWithPath: parts[1]).lastPathComponent
            if parts.count >= 3 && !parts[2].hasPrefix("-") {
                return "\(scriptName) \(parts[2])"
            }
            return scriptName
        }

        if parts.count >= 3 && parts[1] == "run" && packageRunners.contains(lowerFirst) {
            return "\(firstName) \(parts[2])"
        }

        if parts.count >= 2 {
            let second = URL(fileURLWithPath: parts[1]).lastPathComponent
            if parts[1].hasPrefix("-") && parts.count >= 3 {
                let third = URL(fileURLWithPath: parts[2]).lastPathComponent
                return "\(firstName) \(parts[1]) \(third)"
            }
            return "\(firstName) \(second)"
        }

        return firstName
    }

    private static func friendlyServerTag(for proc: RawProcessInfo) -> String {
        let exec = proc.executableName.lowercased()
        if (exec == "node" || exec == "bun"), proc.arguments.count >= 2 {
            let script = URL(fileURLWithPath: proc.arguments[1]).lastPathComponent
            if !script.isEmpty { return script }
        }
        return proc.executableName
    }
}

/// Live Darwin process scanner and safe force-terminator (`SIGTERM` → auto / immediate `SIGKILL`).
actor SessionProcessMonitor {
    private static let gracefulTimeoutMillis: Int = 1500
    private static let pollIntervalMillis: Int = 100

    private var baselinesByChat: [UUID: Set<ProcessIdentity>] = [:]
    private var turnStartByChat: [UUID: TimeInterval] = [:]
    private var ledgerByChat: [UUID: [ProcessIdentity: TrackedProcessEntry]] = [:]
    private var forceKillRequested: Set<String> = []

    func recordTurnBaseline(for chatID: UUID, workspaceDirectory: String?) {
        let snapshot = Self.scanCurrentUserProcesses()
        guard let workspaceCanonical = SessionProcessMatcher.canonicalPath(workspaceDirectory) else {
            baselinesByChat[chatID] = []
            turnStartByChat[chatID] = Date().timeIntervalSince1970
            return
        }
        let selfPID = getpid()
        let currentUID = getuid()
        let existing = Set(
            snapshot
                .filter {
                    !SessionProcessMatcher.isExcluded($0, selfPID: selfPID, currentUID: currentUID)
                        && SessionProcessMatcher.isPath($0.cwd, insideWorkspace: workspaceCanonical)
                }
                .map(\.identity)
        )
        baselinesByChat[chatID] = existing
        turnStartByChat[chatID] = Date().timeIntervalSince1970
    }

    func activeProcesses(
        for chatID: UUID,
        workspaceDirectory: String?,
        commands: [ExecutedCommandRecord],
        conversationWindowStart: TimeInterval?,
        conversationWindowEnd: TimeInterval?,
        stopStates: [String: ProcessStopState]
    ) -> [ManagedBackgroundProcess] {
        let snapshot = Self.scanCurrentUserProcesses()
        let aliveIdentities = Set(snapshot.map(\.identity))
        pruneDeadLedgerEntries(alive: aliveIdentities)

        let selfPID = getpid()
        let currentUID = getuid()

        let ownedByOtherChats = Set(
            ledgerByChat
                .filter { $0.key != chatID }
                .values
                .flatMap(\.keys)
        )

        var chatLedger = ledgerByChat[chatID] ?? [:]

        // 1. Capture newly spawned processes if this chat has an active/recent turn baseline.
        if !commands.isEmpty, let turnStartedAt = turnStartByChat[chatID] {
            let newlyOwned = SessionProcessMatcher.discoverNewlyOwnedProcesses(
                in: snapshot,
                workspaceDirectory: workspaceDirectory,
                baseline: baselinesByChat[chatID] ?? [],
                alreadyOwnedByChat: Set(chatLedger.keys),
                ownedByOtherChats: ownedByOtherChats,
                commands: commands,
                turnStartedAt: turnStartedAt,
                selfPID: selfPID,
                currentUID: currentUID
            )
            let now = Date()
            for proc in newlyOwned {
                chatLedger[proc.identity] = TrackedProcessEntry(
                    identity: proc.identity,
                    recordedCommand: proc.fullCommandLine,
                    recordedAt: now
                )
            }
        }

        // 2. Strict fallback if ledger is empty (e.g., after app restart) and chat executed commands.
        if chatLedger.isEmpty && !commands.isEmpty && baselinesByChat[chatID] == nil {
            let recovered = SessionProcessMatcher.fallbackMatchAfterRestart(
                in: snapshot,
                workspaceDirectory: workspaceDirectory,
                commands: commands,
                conversationWindowStart: conversationWindowStart,
                conversationWindowEnd: conversationWindowEnd,
                ownedByOtherChats: ownedByOtherChats,
                selfPID: selfPID,
                currentUID: currentUID
            )
            let now = Date()
            for proc in recovered {
                chatLedger[proc.identity] = TrackedProcessEntry(
                    identity: proc.identity,
                    recordedCommand: proc.fullCommandLine,
                    recordedAt: now
                )
            }
        }

        if chatLedger.isEmpty {
            ledgerByChat.removeValue(forKey: chatID)
            return []
        }

        ledgerByChat[chatID] = chatLedger
        let matched = snapshot.filter { chatLedger[$0.identity] != nil }
        return SessionProcessMatcher.foldSubtrees(
            matched: matched,
            allSnapshot: snapshot,
            stopStates: stopStates,
            selfPID: selfPID,
            currentUID: currentUID
        )
    }

    func requestImmediateForceKill(processID: String) {
        forceKillRequested.insert(processID)
    }

    /// Safely terminates the entire verified subtree: sends `SIGTERM`, waits up to 1.5s
    /// (or cuts short if `requestImmediateForceKill` is triggered), then escalates to `SIGKILL`.
    func stopProcess(_ target: ManagedBackgroundProcess, chatID: UUID, forceImmediately: Bool) async -> ProcessStopResult {
        forceKillRequested.remove(target.id)
        defer { forceKillRequested.remove(target.id) }

        let verified = verifiedSubtreeMembers(for: target)
        guard !verified.isEmpty else {
            removeFromLedger(identities: target.memberIdentities, chatID: chatID)
            return .stopped
        }

        if forceImmediately {
            let killResult = signalTargets(verified, signal: SIGKILL)
            try? await Task.sleep(for: .milliseconds(200))
            if remainingAlive(verified).isEmpty {
                removeFromLedger(identities: verified.map(\.identity), chatID: chatID)
                return .stopped
            }
            return killResult ?? .failed("进程未能强制结束，请检查权限。")
        }

        // Step 1: Graceful SIGTERM to entire verified subtree (children first, then root).
        let termError = signalTargets(verified, signal: SIGTERM)

        // Step 2: Poll up to 1.5s; escalate immediately if user clicks again for force-kill.
        let steps = Self.gracefulTimeoutMillis / Self.pollIntervalMillis
        for _ in 0..<steps {
            if remainingAlive(verified).isEmpty {
                removeFromLedger(identities: verified.map(\.identity), chatID: chatID)
                return .stopped
            }
            if forceKillRequested.contains(target.id) {
                break
            }
            try? await Task.sleep(for: .milliseconds(Self.pollIntervalMillis))
        }

        // Step 3: Auto-escalate remaining survivors to SIGKILL.
        let survivors = remainingAlive(verified)
        if !survivors.isEmpty {
            let killError = signalTargets(survivors, signal: SIGKILL)
            for _ in 0..<4 {
                if remainingAlive(survivors).isEmpty {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !remainingAlive(survivors).isEmpty {
                return killError ?? termError ?? .failed("无法强制停止该进程（权限不足或已受系统保护）。")
            }
        }

        removeFromLedger(identities: verified.map(\.identity), chatID: chatID)
        return .stopped
    }

    private func pruneDeadLedgerEntries(alive: Set<ProcessIdentity>) {
        for (chatID, entries) in ledgerByChat {
            let remaining = entries.filter { alive.contains($0.key) }
            if remaining.isEmpty {
                ledgerByChat.removeValue(forKey: chatID)
            } else {
                ledgerByChat[chatID] = remaining
            }
        }
    }

    private func removeFromLedger(identities: [ProcessIdentity], chatID: UUID) {
        guard var entries = ledgerByChat[chatID] else { return }
        for identity in identities {
            entries.removeValue(forKey: identity)
        }
        if entries.isEmpty {
            ledgerByChat.removeValue(forKey: chatID)
        } else {
            ledgerByChat[chatID] = entries
        }
    }

    private func verifiedSubtreeMembers(for target: ManagedBackgroundProcess) -> [RawProcessInfo] {
        let snapshot = Self.scanCurrentUserProcesses()
        let selfPID = getpid()
        let currentUID = getuid()
        let expected = Set(target.memberIdentities)

        var matchedByPID: [pid_t: RawProcessInfo] = [:]
        for proc in snapshot where !SessionProcessMatcher.isExcluded(proc, selfPID: selfPID, currentUID: currentUID) {
            if expected.contains(proc.identity) {
                matchedByPID[proc.pid] = proc
            }
        }
        // Also collect any newly forked children of verified members so orphans are not left behind.
        var expanded = true
        while expanded {
            expanded = false
            for proc in snapshot where matchedByPID[proc.pid] == nil
                && !SessionProcessMatcher.isExcluded(proc, selfPID: selfPID, currentUID: currentUID) {
                if matchedByPID[proc.ppid] != nil {
                    matchedByPID[proc.pid] = proc
                    expanded = true
                }
            }
        }
        // Children first, root last.
        return matchedByPID.values.sorted { lhs, rhs in
            if lhs.pid == target.rootIdentity.pid { return false }
            if rhs.pid == target.rootIdentity.pid { return true }
            return lhs.startTime > rhs.startTime
        }
    }

    private func remainingAlive(_ targets: [RawProcessInfo]) -> [RawProcessInfo] {
        let currentUID = getuid()
        return targets.filter { target in
            guard let bsd = Self.readBSDInfo(pid: target.pid) else { return false }
            guard bsd.pbi_status != UInt32(SZOMB) else { return false }
            guard bsd.pbi_uid == currentUID else { return false }
            let currentIdentity = ProcessIdentity(
                pid: target.pid,
                startTime: Self.bsdStartTime(bsd)
            )
            return abs(currentIdentity.startTimeMillis - target.identity.startTimeMillis) <= 50
        }
    }

    private func signalTargets(_ targets: [RawProcessInfo], signal: Int32) -> ProcessStopResult? {
        var firstError: ProcessStopResult?
        let targetPIDs = Set(targets.map(\.pid))
        let snapshot = Self.scanCurrentUserProcesses()

        // Only signal a process group (-pgid) if every live member of that group belongs to our verified subtree.
        var signaledGroups = Set<pid_t>()
        for target in targets where target.pgid > 1 && target.pgid == target.pid {
            let groupMembers = snapshot.filter { $0.pgid == target.pgid }
            let allOwned = !groupMembers.isEmpty && groupMembers.allSatisfy { targetPIDs.contains($0.pid) }
            if allOwned && signaledGroups.insert(target.pgid).inserted {
                if Darwin.kill(-target.pgid, signal) != 0 {
                    let err = errno
                    if err != ESRCH && firstError == nil {
                        firstError = .failed(Self.errnoMessage(err))
                    }
                }
            }
        }

        for target in targets {
            if signaledGroups.contains(target.pgid) {
                continue
            }
            if Darwin.kill(target.pid, signal) != 0 {
                let err = errno
                if err != ESRCH && firstError == nil {
                    firstError = .failed(Self.errnoMessage(err))
                }
            }
        }
        return firstError
    }

    private static func errnoMessage(_ code: Int32) -> String {
        switch code {
        case EPERM: "权限不足，无法终止该进程。"
        default: "终止进程失败（错误码 \(code)）。"
        }
    }

    // MARK: - Darwin libproc / sysctl Process Inspection

    static func scanCurrentUserProcesses() -> [RawProcessInfo] {
        let currentUID = getuid()
        let pids = listAllPIDs()
        var results: [RawProcessInfo] = []
        results.reserveCapacity(min(pids.count, 256))

        for pid in pids where pid > 1 {
            guard let bsd = readBSDInfo(pid: pid),
                  bsd.pbi_uid == currentUID,
                  bsd.pbi_status != UInt32(SZOMB) else {
                continue
            }
            let startTime = bsdStartTime(bsd)
            let execName = extractName(from: bsd)
            let arguments = readArguments(pid: pid)
            let cwd = readWorkingDirectory(pid: pid)
            let ports = readListeningTCPPorts(pid: pid)
            results.append(RawProcessInfo(
                pid: pid,
                ppid: pid_t(bsd.pbi_ppid),
                pgid: pid_t(bsd.pbi_pgid),
                uid: bsd.pbi_uid,
                startTime: startTime,
                executableName: execName,
                arguments: arguments,
                cwd: cwd,
                listeningPorts: ports
            ))
        }
        return results
    }

    private static func listAllPIDs() -> [pid_t] {
        let initialBytes = proc_listallpids(nil, 0)
        guard initialBytes > 0 else { return [] }
        let capacity = Int(initialBytes) / MemoryLayout<pid_t>.stride + 64
        var buffer = Array<pid_t>(repeating: 0, count: capacity)
        let count = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            proc_listallpids(ptr.baseAddress, Int32(ptr.count * MemoryLayout<pid_t>.stride))
        }
        guard count > 0 else { return [] }
        return Array(buffer.prefix(Int(count)))
    }

    private static func readBSDInfo(pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let written = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard written == size else { return nil }
        return info
    }

    private static func bsdStartTime(_ info: proc_bsdinfo) -> TimeInterval {
        TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000.0
    }

    private static func extractName(from info: proc_bsdinfo) -> String {
        let fromName = withUnsafeBytes(of: info.pbi_name) { raw in
            raw.withMemoryRebound(to: CChar.self) { buf in
                buf.baseAddress.map { String(cString: $0) } ?? ""
            }
        }
        if !fromName.isEmpty { return fromName }
        return withUnsafeBytes(of: info.pbi_comm) { raw in
            raw.withMemoryRebound(to: CChar.self) { buf in
                buf.baseAddress.map { String(cString: $0) } ?? ""
            }
        }
    }

    private static func readWorkingDirectory(pid: pid_t) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let written = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard written == size else { return nil }
        let path = withUnsafeBytes(of: vnodeInfo.pvi_cdir.vip_path) { raw in
            raw.withMemoryRebound(to: CChar.self) { buf in
                buf.baseAddress.map { String(cString: $0) } ?? ""
            }
        }
        return path.isEmpty ? nil : path
    }

    private static func readArguments(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }
        // Cap single process argument buffer to 64 KB to keep scanning fast.
        let clampedSize = min(size, 65_536)
        var buffer = Array<UInt8>(repeating: 0, count: clampedSize)
        var actualSize = clampedSize
        guard sysctl(&mib, 3, &buffer, &actualSize, nil, 0) == 0, actualSize > MemoryLayout<Int32>.size else {
            return []
        }

        let argc: Int32 = buffer.withUnsafeBytes { raw in
            raw.load(as: Int32.self)
        }
        guard argc > 0, argc < 512 else { return [] }

        var cursor = MemoryLayout<Int32>.size
        // Skip exec_path (NUL-terminated)
        while cursor < actualSize && buffer[cursor] != 0 {
            cursor += 1
        }
        // Skip padding NUL bytes
        while cursor < actualSize && buffer[cursor] == 0 {
            cursor += 1
        }

        var args: [String] = []
        args.reserveCapacity(Int(min(argc, 32)))
        while cursor < actualSize && args.count < Int(argc) {
            let start = cursor
            while cursor < actualSize && buffer[cursor] != 0 {
                cursor += 1
            }
            if cursor > start, let str = String(bytes: buffer[start..<cursor], encoding: .utf8) {
                args.append(str)
            }
            cursor += 1
        }
        return args
    }

    private static func readListeningTCPPorts(pid: pid_t) -> [UInt16] {
        let estimated = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard estimated > 0 else { return [] }
        let fdCount = Int(estimated) / MemoryLayout<proc_fdinfo>.stride
        guard fdCount > 0, fdCount <= 4096 else { return [] }

        var fds = Array<proc_fdinfo>(repeating: proc_fdinfo(), count: fdCount)
        let bytes = fds.withUnsafeMutableBufferPointer { ptr in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, ptr.baseAddress, Int32(ptr.count * MemoryLayout<proc_fdinfo>.stride))
        }
        guard bytes > 0 else { return [] }
        let actualCount = Int(bytes) / MemoryLayout<proc_fdinfo>.stride

        var ports = Set<UInt16>()
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.stride)
        for i in 0..<actualCount {
            let fd = fds[i]
            guard fd.proc_fdtype == PROX_FDTYPE_SOCKET else { continue }
            var sockInfo = socket_fdinfo()
            let written = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &sockInfo, socketInfoSize)
            guard written == socketInfoSize else { continue }

            let family = sockInfo.psi.soi_family
            let kind = sockInfo.psi.soi_kind
            guard (family == AF_INET || family == AF_INET6), kind == SOCKINFO_TCP else { continue }

            let tcpInfo = sockInfo.psi.soi_proto.pri_tcp
            guard tcpInfo.tcpsi_state == TSI_S_LISTEN else { continue }

            let rawPort = UInt16(truncatingIfNeeded: tcpInfo.tcpsi_ini.insi_lport)
            let hostPort = UInt16(bigEndian: rawPort)
            if hostPort > 0 {
                ports.insert(hostPort)
            }
        }
        return ports.sorted()
    }
}
