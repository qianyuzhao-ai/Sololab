import SwiftUI

struct QuotaCharts: View {
    static let width = CGFloat(QuotaActivity.weekCount) * (DS.Size.quotaCell + DS.Space.xxs) - DS.Space.xxs
    let activity: QuotaActivity
    @State private var hover: QuotaActivity.Day?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                total("近 30 天 Token", activity.month)
                Spacer(minLength: 0)
                total("今日 Token", activity.trend.last?.totals ?? UsageTotals(), alignment: .trailing)
            }
            trend
            HStack(spacing: DS.Space.xs) {
                Text("近 20 周活动")
                Spacer(minLength: 0)
                if let hover {
                    Text(description(hover)).lineLimit(1)
                } else if activity.month.partial(.total) {
                    Text("* 仅含已上报的调用")
                }
            }
            .padding(.top, DS.Space.sm)
            heatmap
        }
        .frame(width: Self.width)
        .font(DS.Typography.caption.monospacedDigit())
        .foregroundStyle(DS.Color.contentSecondary)
        .onChange(of: activity.month.calls) { hover = nil }
    }

    private func total(_ title: String, _ totals: UsageTotals, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: DS.Space.xxs) {
            Text(title)
            Text(UsageFormat.value(totals, .total))
                .font(DS.Typography.quota.monospacedDigit())
                .foregroundStyle(DS.Color.contentPrimary)
                .help(totals[.total]?.formatted() ?? (totals.calls == 0 ? "本机暂无记录" : "ACP 未上报 Token"))
        }
    }

    private var trend: some View {
        let peak = activity.trend.compactMap { $0.totals[.total] }.max() ?? 0
        return HStack(alignment: .bottom, spacing: DS.Space.xxs) {
            ForEach(activity.trend) { day in
                let tokens = day.totals[.total] ?? 0
                let ratio = peak > 0 ? tokens / peak : 0
                RoundedRectangle(cornerRadius: DS.Radius.cell)
                    .fill(tokens > 0 ? DS.Color.contentPrimary : DS.Color.notchTrack)
                    .opacity(tokens > 0 ? 0.45 + 0.55 * ratio : 1)
                    .frame(height: max(DS.Size.guideLineWidth, DS.Size.quotaTrendHeight * ratio))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onHover { hover = $0 ? day : nil }
                    .accessibilityLabel(description(day))
            }
        }
        .frame(height: DS.Size.quotaTrendHeight)
    }

    private var heatmap: some View {
        let peak = activity.weeks.joined().map { $0.totals.calls }.max() ?? 0
        return HStack(spacing: DS.Space.xxs) {
            ForEach(activity.weeks.indices, id: \.self) { week in
                VStack(spacing: DS.Space.xxs) {
                    ForEach(activity.weeks[week]) { day in
                        let intensity = sqrt(Double(day.totals.calls) / Double(max(peak, 1)))
                        let future = day.id > (activity.trend.last?.id ?? .now)
                        RoundedRectangle(cornerRadius: DS.Radius.cell)
                            .fill(DS.Color.notchCell)
                            .overlay {
                                RoundedRectangle(cornerRadius: DS.Radius.cell)
                                    .fill(DS.Color.contentPrimary)
                                    .opacity(intensity * 0.85)
                            }
                            .frame(width: DS.Size.quotaCell, height: DS.Size.quotaCell)
                            .opacity(future ? 0 : 1)
                            .onHover { hover = $0 && !future ? day : nil }
                            .accessibilityLabel(description(day))
                            .accessibilityHidden(future)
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
