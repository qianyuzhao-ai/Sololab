import Foundation

/// Each column is a local calendar week. Unmetered turns still count as activity.
struct QuotaActivity {
    static let weekCount = 40

    struct Day: Identifiable {
        let id: Date
        var totals = UsageTotals()
    }

    let weeks: [[Day]]
    let trend: [Day]
    let month: UsageTotals

    init(_ samples: [UsageSample], agents: Set<Agent> = Set(UsageReport.agents), now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        func offset(_ days: Int, from date: Date) -> Date {
            calendar.date(byAdding: .day, value: days, to: date) ?? date
        }
        let first = offset((1 - Self.weekCount) * 7, from: startOfWeek)
        let report = UsageReport(samples, period: .month, agents: agents, now: now,
                                 calendar: calendar, activityStart: first)
        func day(_ date: Date) -> Day {
            Day(id: date, totals: report.daily[date] ?? UsageTotals())
        }
        weeks = (0..<Self.weekCount).map { week in
            (0..<7).map { day(offset(week * 7 + $0, from: first)) }
        }
        trend = report.trend.map { day($0.id) }
        month = report.total
    }
}
