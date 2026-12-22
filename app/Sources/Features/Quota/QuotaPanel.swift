import SololabCore
import SwiftUI

@MainActor @Observable final class QuotaModel {
    static let agents: [Agent] = [.codex, .agy, .grok]
    private let engine: RustCoreEngineClient
    private(set) var pools: [Agent: [QuotaPool]] = [:]
    private(set) var messages: [Agent: String] = [:]
    private(set) var refreshing = false
    private(set) var updated: Date?

    init(engine: RustCoreEngineClient) {
        self.engine = engine
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let tasks = Self.agents.map { agent in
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
    let openSettings: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected: Agent?
    @State private var hovered: String?
    @State private var activity = QuotaActivity([], agent: nil, now: .now)

    var body: some View {
        VStack(spacing: DS.Space.md) {
            header
            HStack(spacing: DS.Space.xl) {
                allowances
                Rectangle().fill(DS.Color.notchTrack).frame(width: DS.Size.guideLineWidth / 2)
                QuotaCharts(activity: activity)
                    .frame(width: DS.Size.quotaChartWidth)
            }
            .padding(.leading, DS.Space.xl)
            .padding(.bottom, DS.Space.xl)
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(width: DS.Size.quotaWidth, height: DS.Size.quotaHeight)
        .font(DS.Typography.control.monospacedDigit())
        .foregroundStyle(DS.Color.contentPrimary)
        .onChange(of: store.chats.map { $0.usage.count }, initial: true) { summarize() }
        .onChange(of: selected) { summarize() }
        .onChange(of: model.updated) { summarize() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in summarize() }
        .task { await model.refresh() }
    }

    private func summarize() {
        let samples = store.chats.flatMap { chat in
            chat.usage.map { UsageSample(agent: chat.agent, turn: $0) }
        }
        activity = QuotaActivity(samples, agent: selected, now: .now)
    }

    private var header: some View {
        HStack(spacing: DS.Space.xs) {
            tab(nil, "总览")
            tab(.codex, "Codex")
            tab(.agy, "Antigravity")
            tab(.grok, "Grok")
            Spacer(minLength: 0)
            if let date = model.updated {
                Text(String(format: "%02d:%02d", Calendar.current.component(.hour, from: date),
                            Calendar.current.component(.minute, from: date)))
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)
                    .help("上次刷新时间")
            }
            if model.refreshing {
                ProgressView().controlSize(.small)
                    .frame(width: DS.Size.controlSm)
                    .accessibilityLabel("正在查询额度")
            } else {
                IconButton("arrow.triangle.2.circlepath", label: "刷新额度与用量") {
                    Task { await model.refresh() }
                }
            }
            IconButton("gearshape", label: "打开用量统计", action: openSettings)
            IconButton("xmark", label: "关闭面板", action: close)
        }
        .frame(height: DS.Size.barTop)
    }

    private func tab(_ agent: Agent?, _ title: String) -> some View {
        Button {
            withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduced)) { selected = agent }
        } label: {
            HStack(spacing: DS.Space.xs) {
                if agent == nil {
                    Image(systemName: "square.grid.2x2")
                        .font(DS.Typography.captionMedium)
                }
                Text(title)
            }
            .font(DS.Typography.controlMedium)
            .foregroundStyle(selected == agent ? DS.Color.contentPrimary : DS.Color.contentSecondary)
            .padding(.horizontal, DS.Space.sm)
            .frame(height: DS.Size.editorMinHeight)
            .background {
                if selected == agent || hovered == title {
                    RoundedRectangle(cornerRadius: DS.Radius.xs)
                        .fill(selected == agent ? DS.Color.notchSelected : DS.Color.notchCell)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? title : nil }
        .accessibilityAddTraits(selected == agent ? .isSelected : [])
    }

    private var allowances: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.lg) {
                Text("剩余额度").frame(maxWidth: .infinity, alignment: .leading)
                Text("5 小时").frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
                Text("每周").frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
            }
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Color.contentSecondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(QuotaModel.agents.filter { selected == nil || selected == $0 }, id: \.self) { agent in
                        let pools = model.pools[agent] ?? []
                        if pools.isEmpty {
                            HStack(spacing: DS.Space.md) {
                                identity(agent)
                                Spacer(minLength: DS.Space.xs)
                                let message = model.messages[agent] ?? "正在查询…"
                                Text(message)
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                    .lineLimit(1)
                                    .help(message)
                            }
                            .frame(height: DS.Size.quotaRow)
                        } else {
                            ForEach(pools, id: \.id) { pool in
                                HStack(spacing: DS.Space.lg) {
                                    identity(agent, label: pools.count > 1 ? pool.label ?? pool.id : nil)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    meter(pool.fiveHour)
                                    meter(pool.weekly)
                                }
                                .frame(height: DS.Size.quotaRow)
                                if selected != nil {
                                    HStack(spacing: DS.Space.xl) {
                                        resetTime(pool.fiveHour, title: "5 小时")
                                        resetTime(pool.weekly, title: "每周")
                                        Spacer(minLength: 0)
                                    }
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            if selected != nil {
                HStack(spacing: DS.Space.xl) {
                    detail("近 30 天调用", activity.month.calls.formatted() + " 轮")
                    detail("输入 Token", UsageFormat.value(activity.month, .input))
                    detail("输出 Token", UsageFormat.value(activity.month, .output))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if QuotaModel.agents.reduce(0, { $0 + max(1, model.pools[$1]?.count ?? 0) }) < 4 {
                Text("— 表示未上报该周期额度")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(label).font(DS.Typography.caption).foregroundStyle(DS.Color.contentSecondary)
            Text(value).font(DS.Typography.title.monospacedDigit())
        }
    }

    private func identity(_ agent: Agent, label: String? = nil) -> some View {
        HStack(spacing: DS.Space.md) {
            AgentBadge(agent: agent)
            let name = label ?? (agent == .grok ? "Grok" : agent.rawValue)
            Text(name).lineLimit(1).help(name)
        }
    }

    private func meter(_ window: QuotaWindow?) -> some View {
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
            Text(UsageFormat.percent(window?.remaining))
                .frame(width: DS.Size.metricColumn, alignment: .trailing)
        }
        .foregroundStyle(DS.Color.contentSecondary)
        .frame(width: DS.Size.quotaMeterWidth, alignment: .trailing)
        .help(resetDescription(window))
    }

    private func resetDate(_ window: QuotaWindow?) -> Date? {
        guard let raw = window?.resetsAt else { return nil }
        return (try? Date(raw, strategy: .iso8601))
            ?? (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true)))
    }

    @ViewBuilder private func resetTime(_ window: QuotaWindow?, title: String) -> some View {
        if let date = resetDate(window) {
            Text("\(title)额度 · \(date.formatted(.dateTime.month().day().hour().minute())) 重置")
        }
    }

    private func resetDescription(_ window: QuotaWindow?) -> String {
        guard let window else { return "ACP 未上报该周期额度" }
        let text = "剩余 " + UsageFormat.percent(window.remaining)
        guard let date = resetDate(window) else { return text }
        return text + " · " + date.formatted(date: .abbreviated, time: .shortened) + " 重置"
    }
}
