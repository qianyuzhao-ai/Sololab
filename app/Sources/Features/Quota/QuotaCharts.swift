import SwiftUI

struct QuotaCharts: View {
    let activity: QuotaActivity
    let expanded: Bool
    private var cell: CGFloat {
        guard expanded else { return DS.Size.quotaCell }
        let available = DS.Size.quotaWidth - 2 * DS.Space.xxl
        return (available + DS.Space.xxs) / CGFloat(QuotaActivity.weekCount) - DS.Space.xxs
    }
    private var step: CGFloat { cell + DS.Space.xxs }
    @State private var hover: QuotaActivity.Day?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                total("近 30 天 Token", activity.month)
                Spacer(minLength: 0)
                total("今日 Token", activity.trend.last?.totals ?? UsageTotals(), alignment: .trailing)
            }
            trend.padding(.vertical, DS.Space.xl)
            HStack(spacing: DS.Space.xs) {
                Text("近 \(QuotaActivity.weekCount) 周 Token 消耗")
                Spacer(minLength: 0)
                if let hover {
                    Text(description(hover)).lineLimit(1)
                } else if activity.month.partial(.total) {
                    Text("* 仅含已上报的调用")
                } else {
                    Text("少")
                    ForEach(0..<5) { level in
                        mark(Double(level) / 4).frame(width: DS.Space.md, height: DS.Space.md)
                    }
                    Text("多")
                }
            }
            .padding(.top, DS.Space.sm)
            heatmap
            months
        }
        .frame(width: expanded ? nil : step * CGFloat(QuotaActivity.weekCount) - DS.Space.xxs)
        .frame(maxWidth: expanded ? .infinity : nil)
        .font(DS.Typography.caption.monospacedDigit())
        .foregroundStyle(DS.Color.contentSecondary)
        .onChange(of: activity.month.calls) { hover = nil }
    }

    private func total(_ title: String, _ totals: UsageTotals, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: DS.Space.xxs) {
            Text(title)
            Text(UsageFormat.value(totals, .total))
                .font(DS.Typography.quotaTotal.monospacedDigit())
                .foregroundStyle(DS.Color.contentPrimary)
                .help(totals[.total]?.formatted() ?? (totals.calls == 0 ? "本机暂无记录" : "ACP 未上报 Token"))
        }
    }

    private var trend: some View {
        let height = expanded ? DS.Size.quotaWideTrendHeight : DS.Size.quotaTrendHeight
        let peak = activity.trend.compactMap { $0.totals[.total] }.max() ?? 0
        return HStack(alignment: .bottom, spacing: DS.Space.xs) {
            ForEach(activity.trend) { day in
                let tokens = day.totals[.total] ?? 0
                let ratio = peak > 0 ? tokens / peak : 0
                RoundedRectangle(cornerRadius: DS.Radius.cell)
                    .fill(LinearGradient(
                        colors: day.id == activity.trend.last?.id
                            ? [DS.Color.contentPrimary, DS.Color.contentPrimary]
                            : [DS.Color.quotaShort, DS.Color.quotaFade],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .opacity(tokens > 0 ? 0.45 + 0.55 * ratio : 1)
                    .frame(height: max(DS.Size.guideLineWidth, height * ratio))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onHover { hover = $0 ? day : nil }
                    .accessibilityLabel(description(day))
            }
        }
        .frame(height: height)
    }

    private func mark(_ intensity: Double) -> some View {
        RoundedRectangle(cornerRadius: DS.Radius.cell)
            .fill(DS.Color.notchCell)
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.cell)
                    .fill(DS.Color.quotaShort)
                    .opacity(intensity)
            }
    }

    private var heatmap: some View {
        let peak = activity.weeks.joined().compactMap { $0.totals[.total] }.max() ?? 0
        return HStack(spacing: DS.Space.xxs) {
            ForEach(activity.weeks.indices, id: \.self) { week in
                VStack(spacing: DS.Space.xxs) {
                    ForEach(activity.weeks[week]) { day in
                        let tokens = day.totals[.total] ?? 0
                        let future = day.id > (activity.trend.last?.id ?? .now)
                        mark(sqrt(tokens / max(peak, 1)))
                            .frame(width: cell, height: cell)
                            .opacity(future ? 0 : 1)
                            .onHover { hover = $0 && !future ? day : nil }
                            .accessibilityLabel(description(day))
                            .accessibilityHidden(future)
                    }
                }
            }
        }
    }

    private var months: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(activity.weeks.indices, id: \.self) { index in
                Spacer(minLength: 0).frame(width: cell, height: DS.Size.iconLg)
                    .overlay(alignment: .leading) {
                        if let start = activity.weeks[index].first(where: {
                            Calendar.current.component(.day, from: $0.id) == 1
                        }), index < activity.weeks.count - 2 {
                            Text(start.id.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "zh_CN"))))
                                .fixedSize()
                        }
                    }
            }
        }
    }

    private func description(_ day: QuotaActivity.Day) -> String {
        let date = day.id.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
        let tokens = UsageFormat.value(day.totals, .total)
        return "\(date) · \(day.totals.calls) 次 · \(tokens) Token"
    }
}
