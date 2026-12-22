import SwiftUI

struct UsageSettings: View {
    let store: WorkbenchStore
    private static let agents = UsageReport.agents
    @State private var selected = Set(agents)
    @State private var period = UsagePeriod.month
    @State private var updated = Date.now

    var body: some View {
        let report = UsageReport(store.usageSamples, period: period, agents: selected, now: updated)
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            filters
            UsageOverview(report: report, period: period, agents: Self.agents.filter(selected.contains), now: updated)
            UsageDetails(report: report)
            if !store.usageHistory.incomplete.isEmpty {
                let names = store.usageHistory.incomplete.map(\.rawValue).sorted().joined(separator: "、")
                Text("\(names) 部分日志无法读取，统计可能不完整。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            if !store.scanningUsage {
                Text(store.usageSaved ? "已将读取到的用量保存至本机 SQLite。删除原始日志后，已保存的统计仍会保留。" : "用量尚未确认保存，请先保留原始记录。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            Text("每次刷新导入 Codex、Antigravity 和 Pi 从 280 天前至今的本机日志，按模型调用计数。同一 CLI 当天没有日志用量时按本机 ACP 轮次计数。Grok 仅含本机 ACP 记录。费用优先使用上报美元金额，其余按内置单价估算。— 表示数据不足，* 表示仅含部分记录。")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: store.snapshotSamples) { await store.refreshUsage(); updated = .now }
        .onChange(of: store.scanningUsage) { updated = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refresh() }
    }

    private func refresh() {
        Task { await store.refreshUsage() }
    }

    private var filters: some View {
        VStack(spacing: DS.Space.md) {
            HStack(spacing: DS.Space.md) {
                Picker("统计范围", selection: $period) {
                    ForEach(UsagePeriod.allCases, id: \.self) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer(minLength: 0)
                if store.scanningUsage { ProgressView().controlSize(.small) }
                ViewThatFits(in: .horizontal) {
                    Text("更新于 \(updated.formatted(date: .omitted, time: .standard))")
                    Text(updated.formatted(date: .omitted, time: .shortened))
                }
                .font(DS.Typography.caption.monospacedDigit())
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    ActionButton("刷新", systemImage: "arrow.clockwise") { refresh() }
                        .fixedSize()
                    IconButton("arrow.clockwise", label: "刷新用量") { refresh() }
                }
                .disabled(store.scanningUsage)
                .help("重新扫描并汇总本地用量")
            }
            HStack(spacing: DS.Space.md) {
                ForEach(Self.agents, id: \.self) { agent in
                    Toggle(isOn: Binding(get: { selected.contains(agent) }, set: { enabled in
                        if enabled {
                            selected.insert(agent)
                        } else if selected.count > 1 {
                            selected.remove(agent)
                        } else {
                            selected = Set(Self.agents)
                        }
                    })) {
                        HStack(spacing: DS.Space.sm) {
                            AgentBadge(agent: agent)
                            Text(agent.rawValue)
                            Image(systemName: "checkmark")
                                .font(DS.Typography.captionMedium)
                                .opacity(selected.contains(agent) ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                    }
                    .toggleStyle(.button)
                    .fixedSize()
                    .accessibilityLabel(agent.rawValue)
                    .help(selected == [agent] ? "恢复全部 CLI" : "切换 \(agent.rawValue)")
                }
                Spacer(minLength: 0)
            }
        }
    }
}

enum UsageFormat {
    static func tokens(_ value: Double?) -> String {
        guard let value else { return "—" }
        for (unit, suffix) in [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")] where value >= unit {
            return (value / unit).formatted(.number.precision(.fractionLength(0...2))) + suffix
        }
        return value.formatted(.number.precision(.fractionLength(0)))
    }

    static func percent(_ ratio: Double?) -> String {
        ratio?.formatted(.percent.precision(.fractionLength(0...1))) ?? "—"
    }

    static func cost(_ totals: UsageTotals) -> String {
        guard let usd = totals.estimatedUSD else { return "—" }
        let amount = usd > 0 && usd < 0.01
            ? "<$0.01"
            : usd.formatted(.currency(code: "USD").precision(.fractionLength(2)))
        return amount + (totals.pricedCalls < totals.calls ? "*" : "")
    }

    static func detail(_ row: UsageRow) -> String {
        let summary = "\(row.title)\n用量费用 \(cost(row.totals)) · 已计入 \(row.totals.pricedCalls)/\(row.totals.calls) 次"
        guard case .model(_, let model) = row.id else { return summary }
        guard let price = ModelPrice.lookup(model) else { return summary }
        return """
        \(summary)
        每百万 Token（美元）
        输入 \(price.input) · 缓存读取 \(price.cached) · 缓存写入 \(price.cacheWrite) · 输出 \(price.output)
        """
    }

    static func value(_ totals: UsageTotals, _ column: UsageColumn, percent: Bool = false) -> String {
        if percent, column.denominator != nil { return self.percent(totals.ratio(column)) }
        if column == .calls { return totals.calls.formatted() }
        return tokens(totals[column]) + (totals.partial(column) ? "*" : "")
    }
}

private struct UsageOverview: View {
    let report: UsageReport
    let period: UsagePeriod
    let agents: [Agent]
    let now: Date
    private var totals: UsageTotals { report.total }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.xxl) {
                    trend.frame(minWidth: DS.Size.sidebarMinWidth, idealWidth: DS.Size.sidebarMinWidth)
                    shares.frame(width: DS.Size.menuWidth)
                }
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    trend
                    shares
                }
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.lg) {
                    input
                    cache
                    output
                    cost
                }
                VStack(spacing: DS.Space.lg) {
                    HStack(spacing: DS.Space.lg) { input; cache }
                    HStack(spacing: DS.Space.lg) { output; cost }
                }
            }
        }
        .padding(DS.Space.xl)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private var trend: some View {
        let maximum = report.trend.compactMap(\.tokens).max() ?? 0
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            Text("Token 总消耗")
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                Text(UsageFormat.value(totals, .total))
                    .font(DS.Typography.metric.monospacedDigit())
                    .foregroundStyle(DS.Color.contentPrimary)
                    .help(totals[.total]?.formatted() ?? "暂无总量")
                Text("\(totals.calls) 次 · 平均 \(UsageFormat.tokens(totals.average))")
                    .lineLimit(1)
                    .help("仅对上报总量的 \(totals.reported) 次取平均值")
            }
            if totals.reported == 0 {
                Text(totals.calls == 0 ? "所选范围内暂无用量记录" : "CLI 未上报 Token 用量")
                    .frame(maxWidth: .infinity, minHeight: DS.Size.trendHeight, alignment: .leading)
            } else {
                HStack(alignment: .bottom, spacing: report.trend.count > 30 ? 0 : DS.Space.xxs) {
                    ForEach(report.trend) { bucket in
                        let value = bucket.tokens ?? 0
                        let height = maximum > 0 ? DS.Size.trendHeight * value / maximum : 0
                        let span = bucket.id == bucket.lastDay ? axis(bucket.id) : "\(axis(bucket.id)) – \(axis(bucket.lastDay))"
                        let label = "\(span) · \(bucket.tokens?.formatted() ?? "—")"
                        UnevenRoundedRectangle(topLeadingRadius: DS.Radius.xs, topTrailingRadius: DS.Radius.xs)
                            .fill(value > 0 ? DS.Color.accent : DS.Color.surfaceSelected)
                            .frame(height: max(height, DS.Size.guideLineWidth))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .contentShape(Rectangle())
                            .help(label)
                            .accessibilityLabel(label)
                    }
                }
                .frame(height: DS.Size.trendHeight)
                HStack(spacing: DS.Space.xs) {
                    Text(axis(report.trend.first?.id ?? now))
                    Spacer(minLength: 0)
                    Text(period == .today ? "每小时用量" : "用量趋势")
                    Spacer(minLength: 0)
                    Text(axis(period == .today ? report.trend.last?.id ?? now : now))
                }
            }
        }
        .font(DS.Typography.caption.monospacedDigit())
        .foregroundStyle(DS.Color.contentSecondary)
    }

    private func axis(_ date: Date) -> String {
        if period == .today { return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()) }
        if period == .all { return date.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits)) }
        return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }

    private var shares: some View {
        let rows = report.rows(.agent)
        let order = rows.compactMap(\.agent) + agents.filter { agent in !rows.contains { $0.agent == agent } }
        return VStack(alignment: .leading, spacing: DS.Space.lg) {
            Text("各 CLI 用量占比")
            Grid(alignment: .leading, horizontalSpacing: DS.Space.sm, verticalSpacing: DS.Space.lg) {
                ForEach(order, id: \.self) { agent in
                    let row = rows.first { $0.agent == agent }?.totals ?? UsageTotals()
                    let ratio = row[.total].flatMap { value in
                        totals[.total].flatMap { $0 > 0 ? value / $0 : nil }
                    }
                    GridRow {
                        AgentBadge(agent: agent, showsName: true)
                            .fixedSize()
                        GeometryReader { bounds in
                            Capsule().fill(DS.Color.surfaceSelected)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(DS.Color.agent(agent))
                                        .frame(width: bounds.size.width * (ratio ?? 0))
                                }
                        }
                        .frame(height: DS.Space.sm)
                        Text(UsageFormat.value(row, .total))
                            .foregroundStyle(DS.Color.contentPrimary)
                            .frame(width: DS.Size.metricColumn, alignment: .trailing)
                        Text(UsageFormat.percent(ratio))
                            .frame(width: DS.Size.barTop, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(DS.Typography.caption.monospacedDigit())
        .foregroundStyle(DS.Color.contentSecondary)
    }

    private var input: some View {
        metric("输入", UsageFormat.value(totals, .input), "占比 \(UsageFormat.percent(totals.ratio(.input)))")
    }

    private var cache: some View {
        metric("缓存读取", UsageFormat.value(totals, .cached), "命中率 \(UsageFormat.percent(totals.ratio(.cached)))")
    }

    private var output: some View {
        metric("输出", UsageFormat.value(totals, .output), "推理 \(UsageFormat.value(totals, .thought))")
    }

    private var cost: some View {
        let coverage = totals.pricedCalls < totals.calls
            ? "已计入 \(totals.pricedCalls)/\(totals.calls) 次"
            : "\(totals.calls) 次调用"
        return metric("用量费用", UsageFormat.cost(totals), coverage)
            .help("上报金额 \(totals.billedCalls) 次，估算 \(totals.pricedCalls - totals.billedCalls) 次。估算未计工具费或订阅优惠。")
    }

    private func metric(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
            Text(value)
                .font(DS.Typography.title.monospacedDigit())
                .foregroundStyle(DS.Color.contentPrimary)
            Text(detail)
        }
        .font(DS.Typography.caption.monospacedDigit())
        .foregroundStyle(DS.Color.contentSecondary)
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct UsageDetails: View {
    let report: UsageReport
    @State private var group = UsageGrouping.model
    @State private var query = ""
    @State private var percent = false
    @State private var sort: UsageColumn? = .total
    @State private var ascending = false

    var body: some View {
        let rows = report.rows(group, query: query, sort: sort, ascending: ascending, percent: percent)
        let subtotal = rows.reduce(into: UsageTotals()) { $0.merge($1.totals) }
        VStack(spacing: DS.Space.lg) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.md) {
                    groupingControls(counts: true)
                    search.frame(minWidth: DS.Size.editorMaxHeight)
                }
                VStack(spacing: DS.Space.md) {
                    ViewThatFits(in: .horizontal) {
                        groupingControls(counts: true)
                        groupingControls(counts: false)
                    }
                    search
                }
            }
            if rows.isEmpty {
                Text(report.total.calls == 0 ? "在 Sololab 中完成对话后，这里会显示用量明细。" : "没有匹配的\(group.rawValue)")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .frame(maxWidth: .infinity, minHeight: DS.Size.trendHeight)
                    .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md))
            } else {
                ScrollView(.horizontal) {
                    LazyVStack(spacing: 0) {
                        tableRow()
                        ForEach(rows) { row in
                            Divider()
                            tableRow(row, totals: row.totals)
                        }
                        Divider()
                        tableRow(totals: subtotal)
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        max(width, DS.Size.usageTableMinWidth)
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .background(DS.Color.surfaceSunken)
                .clipShape(.rect(cornerRadius: DS.Radius.md, style: .continuous))
            }
        }
        .onChange(of: group) {
            query = ""
            sort = group == .day ? nil : .total
            ascending = false
        }
    }

    private func groupingControls(counts: Bool) -> some View {
        HStack(spacing: DS.Space.md) {
            Picker("分组方式", selection: $group) {
                ForEach(UsageGrouping.allCases, id: \.self) { category in
                    Text(counts ? "\(category.rawValue) (\(report.count(category)))" : category.rawValue).tag(category)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Picker("显示方式", selection: $percent) {
                Text("数值").tag(false)
                Text("行内占比").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .help("输入和输出占总量的比例，缓存占输入的比例，推理占输出的比例")
        }
        .controlSize(.small)
    }

    private var search: some View {
        SearchField("筛选\(group.rawValue)", text: $query)
    }

    private func tableRow(_ row: UsageRow? = nil, totals: UsageTotals? = nil) -> some View {
        HStack(spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                if let row {
                    if let agent = row.agent { AgentBadge(agent: agent) }
                    Text(row.title)
                        .truncationMode(.middle)
                        .help(UsageFormat.detail(row))
                } else if totals == nil {
                    heading(group.rawValue, nil)
                } else {
                    Text("合计")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(UsageColumn.allCases, id: \.self) { column in
                HStack(spacing: 0) {
                    if let totals {
                        Text(UsageFormat.value(totals, column, percent: percent))
                            .foregroundStyle(column == .total || row == nil ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                            .help("\(column.rawValue) · \(totals[column]?.formatted() ?? "—")")
                    } else {
                        heading(column.rawValue, column)
                    }
                }
                .frame(width: DS.Size.metricColumn, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .font((row == nil ? DS.Typography.captionMedium : DS.Typography.caption).monospacedDigit())
        .foregroundStyle(DS.Color.contentPrimary)
        .frame(height: DS.Size.rowSidebar)
    }

    private func heading(_ title: String, _ column: UsageColumn?) -> some View {
        Button {
            ascending = sort == column ? !ascending : column == nil && group != .day
            sort = column
        } label: {
            HStack(spacing: DS.Space.xxs) {
                if sort == column {
                    Image(systemName: ascending ? "arrow.up" : "arrow.down")
                }
                Text(title)
            }
            .foregroundStyle(sort == column ? DS.Color.contentPrimary : DS.Color.contentSecondary)
        }
        .buttonStyle(.plain)
        .help("按\(title)排序")
    }
}
