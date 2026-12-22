import SololabCore
import SwiftUI

@MainActor @Observable final class QuotaModel {
    var activity: QuotaActivity?
    private var agents: [Agent] { engine.configuredAgents }
    private let engine: RustCoreEngineClient
    private(set) var pools: [Agent: [QuotaPool]] = [:]
    private(set) var messages: [Agent: String] = [:]
    private(set) var refreshing = false
    private(set) var updated: Date?

    var visibleAgents: [Agent] {
        agents.filter { pools[$0]?.isEmpty == false }
    }

    var refreshHelp: String {
        let reasons = agents.compactMap { agent in
            messages[agent].map { "\(agent.rawValue) · \($0)" }
        }
        return (["刷新额度与用量"] + reasons).joined(separator: "\n")
    }

    init(engine: RustCoreEngineClient) {
        self.engine = engine
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let tasks = agents.map { agent in
            Task {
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
        for task in tasks { await task.value }
        updated = .now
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
            HStack(spacing: DS.Space.xl) {
                allowances
                Rectangle().fill(DS.Color.notchTrack).frame(width: DS.Size.guideLineWidth / 2)
                if let activity = model.activity {
                    QuotaCharts(activity: activity)
                } else {
                    ProgressView()
                        .frame(width: QuotaCharts.width)
                        .accessibilityLabel("正在汇总用量")
                }
            }
            .padding(.leading, DS.Space.xl)
            .padding(.bottom, DS.Space.xl)
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(width: DS.Size.quotaWidth, height: DS.Size.quotaHeight)
        .font(DS.Typography.control.monospacedDigit())
        .foregroundStyle(DS.Color.contentPrimary)
        .background {
            // Mount observers only after opening. Even reading snapshotSamples walks all chats.
            if presentation.didExpand {
                let snapshots = store.snapshotSamples
                Rectangle().hidden()
                    .task { await model.refresh() }
                    .task(id: snapshots) { await store.refreshUsage() }
                    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                        day = .now
                    }
                    .task(id: SummaryKey(day: day, scanning: store.scanningUsage, snapshots: snapshots)) {
                        guard !store.scanningUsage else { return }
                        let history = store.usageHistory
                        let activity = await Task.detached(priority: .userInitiated) {
                            QuotaActivity(history.merging(snapshots), now: .now)
                        }.value
                        guard !Task.isCancelled, presentation.didExpand else { return }
                        model.activity = activity
                    }
            }
        }
    }

    private struct SummaryKey: Equatable {
        let day: Date
        let scanning: Bool
        let snapshots: [UsageSample]
    }

    private var header: some View {
        HStack(spacing: DS.Space.xs) {
            Text("总览")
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
            if model.refreshing || store.scanningUsage {
                ProgressView().controlSize(.small)
                    .frame(width: DS.Size.controlSm)
                    .accessibilityLabel("正在查询额度")
            } else {
                IconButton("arrow.triangle.2.circlepath", label: model.refreshHelp) {
                    Task { await model.refresh() }
                    Task { await store.refreshUsage() }
                }
                .disabled(!presentation.didExpand)
            }
            IconButton("gearshape", label: "打开用量统计", action: openSettings)
            IconButton("xmark", label: "关闭面板", action: close)
        }
        .frame(height: DS.Size.barTop)
    }

    private var allowances: some View {
        let agents = model.visibleAgents
        let pools = agents.flatMap { model.pools[$0] ?? [] }
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.lg) {
                Text("剩余额度").frame(maxWidth: .infinity, alignment: .leading)
                Text("5 小时").frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
                Text("每周").frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
            }
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Color.contentSecondary)
            if agents.isEmpty {
                Text(model.refreshing || model.updated == nil ? "正在查询额度…" : "暂无可用额度数据")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .help(model.refreshHelp)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(agents, id: \.self) { agent in
                            ForEach(model.pools[agent] ?? [], id: \.id) { pool in
                                let hasReset = pool.fiveHour?.resetsAt != nil || pool.weekly?.resetsAt != nil
                                HStack(spacing: DS.Space.lg) {
                                    identity(agent, pool: pool)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    meter(pool.fiveHour, hasReset: hasReset)
                                    meter(pool.weekly, hasReset: hasReset)
                                }
                                .frame(height: DS.Size.quotaRow)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                if pools.contains(where: { $0.fiveHour == nil || $0.weekly == nil }) {
                    Text("— 表示未上报该周期额度")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
        }
    }

    private func identity(_ agent: Agent, pool: QuotaPool) -> some View {
        let label = pool.label ?? pool.id
        let name: String = switch (agent, label) {
        case (.agy, "Gemini Models"): "Gemini 模型"
        case (.agy, "Claude and GPT models"): "Claude 和 GPT"
        case (_, _) where agent != .agy && model.pools[agent]?.count == 1: agent.rawValue
        default: label
        }
        return HStack(spacing: DS.Space.md) {
            AgentBadge(agent: agent)
            Text(name).lineLimit(1).help("\(agent.rawValue) · \(label)")
        }
    }

    private func meter(_ window: QuotaWindow?, hasReset: Bool) -> some View {
        let reset = QuotaReset(window?.resetsAt)
        let percent = UsageFormat.percent(window?.remaining)
        let summary = window == nil ? "ACP 未上报该周期额度" : "剩余 " + percent
        return VStack(alignment: .trailing, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                if let window {
                    GeometryReader { proxy in
                        Capsule().fill(DS.Color.notchTrack)
                            .overlay(alignment: .leading) {
                                Capsule().fill(DS.Color.contentPrimary)
                                    .frame(width: proxy.size.width * window.remaining)
                            }
                    }
                    .frame(height: DS.Space.sm)
                }
                Text(percent)
                    .frame(width: DS.Size.metricColumn, alignment: .trailing)
            }
            if hasReset {
                Text(reset.map { "\($0.short) 重置" } ?? " ")
                    .font(DS.Typography.caption.monospacedDigit())
                    .lineLimit(1)
                    .accessibilityHidden(reset == nil)
            }
        }
        .foregroundStyle(DS.Color.contentSecondary)
        .frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
        .help(summary + (reset.map { " · \($0.full) 重置" } ?? ""))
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
