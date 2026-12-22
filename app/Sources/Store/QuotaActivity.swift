import Foundation

/// Each column is a local calendar week. Unmetered turns still count as activity.
struct QuotaActivity {
    struct Day: Identifiable {
        let id: Date
        var totals = UsageTotals()
    }

    let weeks: [[Day]]
    let trend: [Day]
    let month: UsageTotals

    init(_ samples: [UsageSample], agent: Agent?, now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        func offset(_ days: Int, from date: Date) -> Date {
            calendar.date(byAdding: .day, value: days, to: date) ?? date
        }
        let first = offset(-19 * 7, from: startOfWeek)
        var daily: [Date: UsageTotals] = [:]
        for sample in samples where (agent == nil || agent == sample.agent)
            && sample.date >= first && sample.date <= now {
            daily[calendar.startOfDay(for: sample.date), default: UsageTotals()].add(sample.turn, estimate: nil)
        }
        func day(_ date: Date) -> Day {
            Day(id: date, totals: daily[date] ?? UsageTotals())
        }
        weeks = (0..<20).map { week in
            (0..<7).map { day(offset(week * 7 + $0, from: first)) }
        }
        trend = (-29...0).map { day(offset($0, from: today)) }
        month = trend.reduce(into: UsageTotals()) { $0.merge($1.totals) }
    }
}
