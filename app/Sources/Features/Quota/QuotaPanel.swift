import SololabCore
import SwiftUI

@MainActor @Observable final class QuotaModel {
    static let freshnessInterval: TimeInterval = 60

    var activity: QuotaActivity?
    private var agents: [Agent] { engine.configuredAgents }
    private let engine: RustCoreEngineClient
    private(set) var pools: [Agent: [QuotaPool]] = [:]
    private(set) var messages: [Agent: String] = [:]
    private(set) var refreshing = false
    private(set) var updated: Date?
    private var activeTasks: [Agent: (id: UUID, task: Task<Void, Never>)] = [:]
    private var quotaDirty = false
    private var usageDirty = false
    private var quotaSnapshots: [UsageSample]?
    private var usageUpdatedAt: Date?
    private var summarizedUsageRevision: Int?
    private var summarizedSnapshots: [UsageSample]?
    private var summarizedDay: Date?

    var hasPi: Bool { agents.contains(.pi) }

    var visibleAgents: [Agent] {
        agents.filter { pools[$0]?.isEmpty == false }
    }

    var meteredNotice: String? {
        let notices = agents.compactMap { agent -> String? in
            guard let message = messages[agent], message.contains("按量计费") else { return nil }
            if agent == .pi || visibleAgents.isEmpty && agents.count == 1 { return message }
            return "\(agent.rawValue) · \(message)"
        }
        return notices.isEmpty ? nil : notices.joined(separator: "\n")
    }

    var refreshHelp: String {
        let reasons = agents.compactMap { agent in
            messages[agent].map { $0.hasPrefix(agent.rawValue + " ") ? $0 : "\(agent.rawValue) · \($0)" }
        }
        return (["刷新额度与用量"] + reasons).joined(separator: "\n")
    }

    init(engine: RustCoreEngineClient) {
        self.engine = engine
    }

    func markDirty() {
        quotaDirty = true
        usageDirty = true
    }

    func recordUnavailable(_ message: String, for agent: Agent) {
        pools[agent] = nil
        messages[agent] = message
    }

    func markLaunchSynced(snapshots: [UsageSample], now: Date = .now) {
        quotaSnapshots = snapshots
        if activeTasks.isEmpty {
            updated = now
            quotaDirty = false
        }
    }

    @discardableResult
    func startRefresh(for agent: Agent) -> Task<Void, Never> {
        if let existing = activeTasks[agent] {
            return existing.task
        }
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.fetchQuota(for: agent)
            if self.activeTasks[agent]?.id == token {
                self.activeTasks[agent] = nil
            }
            self.refreshing = !self.activeTasks.isEmpty
            if self.activeTasks.isEmpty {
                self.updated = .now
                self.quotaDirty = false
            }
        }
        activeTasks[agent] = (token, task)
        refreshing = true
        return task
    }

    func refresh(snapshots: [UsageSample]? = nil, now: Date = .now) async {
        if refreshing {
            let pending = activeTasks.values.map(\.task)
            for task in pending { await task.value }
            return
        }
        let targets = agents
        guard !targets.isEmpty else {
            updated = now
            quotaDirty = false
            if let snapshots { quotaSnapshots = snapshots }
            return
        }
        let tasks = targets.map { startRefresh(for: $0) }
        for task in tasks { await task.value }
        updated = now
        quotaDirty = false
        if let snapshots { quotaSnapshots = snapshots }
    }

    func refreshIfNeeded(snapshots: [UsageSample], now: Date = .now) async {
        guard !refreshing else { return }
        if !quotaDirty,
           let updated,
           now.timeIntervalSince(updated) < Self.freshnessInterval,
           quotaSnapshots == snapshots {
            return
        }
        await refresh(snapshots: snapshots, now: now)
    }

    func prefetchUsage(in store: WorkbenchStore, day: Date = .now) async {
        await refreshUsage(in: store, day: day)
    }

    func refreshUsage(in store: WorkbenchStore, day: Date = .now) async {
        await store.refreshUsage()
        usageUpdatedAt = .now
        usageDirty = false
        await summarizeActivity(
            history: store.usageHistory,
            usageRevision: store.usageRevision,
            snapshots: store.snapshotSamples,
            day: day
        )
    }

    func refreshUsageIfNeeded(
        in store: WorkbenchStore,
        snapshots: [UsageSample],
        day: Date = .now,
        now: Date = .now
    ) async {
        let stale = usageUpdatedAt.map { now.timeIntervalSince($0) >= Self.freshnessInterval } ?? true
        let dayChanged = summarizedDay.map { !Calendar.current.isDate($0, inSameDayAs: day) } ?? true
        guard usageDirty || stale || dayChanged || summarizedSnapshots != snapshots else { return }
        await store.refreshUsage()
        usageUpdatedAt = .now
        usageDirty = false
    }

    func needsActivitySummary(usageRevision: Int, snapshots: [UsageSample], day: Date) -> Bool {
        guard activity != nil else { return true }
        guard summarizedUsageRevision == usageRevision, summarizedSnapshots == snapshots else { return true }
        guard let summarizedDay else { return true }
        return !Calendar.current.isDate(summarizedDay, inSameDayAs: day)
    }

    func summarizeActivity(
        history: UsageHistory,
        usageRevision: Int,
        snapshots: [UsageSample],
        day: Date = .now
    ) async {
        let computed = await Task.detached(priority: .userInitiated) {
            QuotaActivity(history.merging(snapshots), now: day)
        }.value
        guard !Task.isCancelled else { return }
        activity = computed
        summarizedUsageRevision = usageRevision
        summarizedSnapshots = snapshots
        summarizedDay = day
    }

    /// Waits for an in-flight quota task up to `timeout` without cancelling it if it outlives launch.
    static func wait(_ task: Task<Void, Never>, upTo timeout: Duration) async {
        @MainActor final class Gate {
            private var continuation: CheckedContinuation<Void, Never>?
            private var timer: Task<Void, Never>?

            init(_ continuation: CheckedContinuation<Void, Never>) {
                self.continuation = continuation
            }

            func setTimer(_ timer: Task<Void, Never>) {
                self.timer = timer
            }

            func finish() {
                guard let continuation else { return }
                self.continuation = nil
                timer?.cancel()
                timer = nil
                continuation.resume()
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = Gate(continuation)
            gate.setTimer(Task { @MainActor in
                try? await Task.sleep(for: timeout)
                gate.finish()
            })
            Task { @MainActor in
                await task.value
                gate.finish()
            }
        }
    }

    private func fetchQuota(for agent: Agent) async {
        do {
            let result = try await engine.accountQuota(for: agent)
            pools[agent] = result
            messages[agent] = result.isEmpty ? "ACP 未上报周期额度" : nil
        } catch {
            // Do not present an old account's snapshot after a sign-in change.
            pools[agent] = nil
            if case HistoryError.Unavailable(let message) = error {
                messages[agent] = message
            } else {
                messages[agent] = "额度查询失败"
            }
        }
    }
}

struct QuotaPanel: View {
    let store: WorkbenchStore
    let model: QuotaModel
    let presentation: NotchPresentation
    let openSettings: () -> Void
    let close: () -> Void
    @State private var day = Date.now

    var body: some View {
        VStack(spacing: DS.Space.md) {
            header
            HStack(spacing: DS.Space.xxl) {
                if let activity = model.activity {
                    QuotaCharts(activity: activity, expanded: model.visibleAgents.isEmpty)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("正在汇总用量")
                }
                if !model.visibleAgents.isEmpty {
                    separator.frame(width: DS.Size.guideLineWidth)
                    allowances
                }
            }
            .frame(maxHeight: .infinity)
            if model.hasPi {
                separator.frame(height: DS.Size.guideLineWidth)
                HStack(spacing: DS.Space.lg) {
                    AgentBadge(agent: .pi)
                    Text("Pi · API 余额")
                    Spacer()
                    Text("DeepSeek / ChatGPT")
                    Text("ACP 未上报余额")
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                .padding(.top, DS.Space.md)
                .help(model.messages[.pi] ?? "当前 Pi ACP 未提供上游账户余额")
            } else if let notice = model.meteredNotice {
                Text(notice).font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
        .padding(.horizontal, DS.Space.xxl)
        .padding(.bottom, DS.Space.xxl)
        .frame(width: DS.Size.quotaWidth, height: DS.Size.quotaHeight)
        .font(DS.Typography.control.monospacedDigit())
        .foregroundStyle(DS.Color.contentPrimary)
        .background {
            // Mount observers only after opening. Even reading snapshotSamples walks all chats.
            if presentation.didExpand {
                let snapshots = store.snapshotSamples
                Rectangle().hidden()
                    .task {
                        guard store.launchStatus == nil else { return }
                        await model.refreshIfNeeded(snapshots: snapshots)
                    }
                    .task(id: UsageRefreshKey(day: day, snapshots: snapshots)) {
                        guard store.launchStatus == nil else { return }
                        await model.refreshUsageIfNeeded(in: store, snapshots: snapshots, day: day)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                        day = .now
                    }
                    .task(id: SummaryKey(day: day, scanning: store.scanningUsage, revision: store.usageRevision, snapshots: snapshots)) {
                        guard !store.scanningUsage else { return }
                        guard model.needsActivitySummary(usageRevision: store.usageRevision, snapshots: snapshots, day: day) else { return }
                        await model.summarizeActivity(
                            history: store.usageHistory,
                            usageRevision: store.usageRevision,
                            snapshots: snapshots,
                            day: day
                        )
                    }
            }
        }
    }

    private struct UsageRefreshKey: Equatable {
        let day: Date
        let snapshots: [UsageSample]
    }

    private struct SummaryKey: Equatable {
        let day: Date
        let scanning: Bool
        let revision: Int
        let snapshots: [UsageSample]
    }

    private var header: some View {
        HStack(spacing: DS.Space.xs) {
            Text("用量统计")
                .font(DS.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let date = model.updated {
                Text(String(format: "%02d:%02d", Calendar.current.component(.hour, from: date),
                            Calendar.current.component(.minute, from: date)))
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)
                    .help("上次刷新时间")
            }
            if model.refreshing || store.scanningUsage || store.launchStatus != nil {
                ProgressView().controlSize(.small)
                    .frame(width: DS.Size.controlSm)
                    .accessibilityLabel("正在查询额度")
            } else {
                IconButton("arrow.triangle.2.circlepath", label: model.refreshHelp) {
                    Task { await model.refresh(snapshots: store.snapshotSamples) }
                    Task { await model.refreshUsage(in: store, day: day) }
                }
                .disabled(!presentation.didExpand)
            }
            IconButton("gearshape", label: "打开用量统计", action: openSettings)
            IconButton("xmark", label: "关闭面板", action: close)
        }
        .frame(height: DS.Size.barTop)
    }

    private var separator: some View {
        Rectangle().fill(DS.Color.notchTrack)
    }

    private var allowances: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            Text("剩余额度").fontWeight(.semibold)
            ViewThatFits(in: .vertical) {
                allowanceRows.fixedSize(horizontal: false, vertical: true)
                ScrollView { allowanceRows }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var allowanceRows: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            ForEach(model.visibleAgents.sorted { $0 == .agy && $1 != .agy }, id: \.self) { agent in
                ForEach(model.pools[agent] ?? [], id: \.id) { pool in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        identity(agent, pool: pool)
                        if let window = pool.fiveHour {
                            meter("5 小时", window, DS.Color.quotaShort)
                        }
                        if let window = pool.weekly {
                            meter("每周", window, DS.Color.quotaWeek)
                        }
                    }
                }
            }
        }
    }

    private func identity(_ agent: Agent, pool: QuotaPool) -> some View {
        let label = pool.label ?? pool.id
        let name: String = switch (agent, label) {
        case (.agy, "Gemini Models"): "Gemini"
        case (.agy, "Claude and GPT models"): "Claude/GPT"
        case (_, _) where agent != .agy && model.pools[agent]?.count == 1: agent.rawValue
        default: label
        }
        return HStack(spacing: DS.Space.md) {
            AgentBadge(agent: agent)
            Text(name).lineLimit(1).help("\(agent.rawValue) · \(label)")
        }
    }

    private func meter(_ label: String, _ window: QuotaWindow, _ tint: Color) -> some View {
        let reset = QuotaReset(window.resetsAt)
        let percent = UsageFormat.percent(window.remaining)
        let summary = "\(label)剩余 \(percent)" + (reset.map { " · \($0.full) 重置" } ?? "")
        return HStack(spacing: DS.Space.sm) {
            Text(label)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .frame(width: DS.Size.quotaPeriodWidth, alignment: .leading)
            GeometryReader { proxy in
                Capsule().fill(DS.Color.notchTrack)
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint)
                            .frame(width: proxy.size.width * min(1, max(0, window.remaining)))
                    }
            }
            .frame(height: DS.Space.md)
            Text(percent).fontWeight(.semibold)
                .frame(width: DS.Size.metricColumn, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .help(summary)
    }
}

/// Codex provides an absolute timestamp. Antigravity already prints the host's
/// wall time, so preserve it instead of guessing the offset of abbreviations like CST.
struct QuotaReset {
    let short: String
    let full: String

    init?(_ value: String?, timeZone: TimeZone = .current) {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let date = (try? Date(raw, strategy: .iso8601))
            ?? (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true))) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "MM/dd HH:mm"
            short = formatter.string(from: date)
            formatter.dateFormat = "yyyy-MM-dd HH:mm z"
            full = formatter.string(from: date)
        } else if let match = raw.wholeMatch(of: /\d{4}-(\d{2})-(\d{2}) (\d{2}:\d{2})(?: \S+)?/) {
            short = "\(match.1)/\(match.2) \(match.3)"
            full = raw
        } else {
            short = raw
            full = raw
        }
    }
}
