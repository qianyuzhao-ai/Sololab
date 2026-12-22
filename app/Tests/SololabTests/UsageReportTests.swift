import Foundation
import SololabCore
import Testing
@testable import Sololab

struct UsageReportTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func sample(_ agent: Agent, offset: TimeInterval = 0, model: String = "test",
                        reported: Bool = true, currency: String = "USD") -> UsageSample {
        UsageSample(agent: agent, turn: TurnUsage(
            completedAt: now.timeIntervalSince1970 + offset, model: model,
            input: reported ? 80 : nil, cachedRead: reported ? 60 : nil,
            output: reported ? 20 : nil, thought: reported ? 0 : nil, total: reported ? 100 : nil,
            cost: reported ? UsageCost(amount: 0.5, currency: currency) : nil
        ))
    }

    @Test func periodUsesLocalDaysAndFiltersAgents() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let start = calendar.startOfDay(for: now).timeIntervalSince(now)
        let week = start - 6 * 86400
        let samples = [sample(.codex, offset: week - 1), sample(.codex, offset: week),
                       sample(.codex, offset: start), sample(.agy), sample(.codex, offset: 1)]
        let report = UsageReport(samples, period: .week, agents: [.codex], now: now, calendar: calendar)
        #expect(report.trend.map(\.tokens) == [100, nil, nil, nil, nil, nil, 100])
        #expect(report.total.calls == 2)
        #expect(report.rows(.day, sort: nil).map(\.title) == ["2023-11-15", "2023-11-09"])
        let today = UsageReport(samples, period: .today, agents: [.codex], now: now, calendar: calendar)
        #expect(today.trend.count == 24 && today.trend.first?.tokens == 100)
        #expect(today.total.calls == 1)
    }

    @Test func groupingPreservesUnknownValuesAndCurrencies() throws {
        let samples = [sample(.codex), sample(.codex, model: "other", reported: false), sample(.agy, currency: "EUR")]
        let report = UsageReport(samples, period: .month, agents: [.codex, .agy], now: now)
        #expect(report.total.calls == 3 && report.total.reported == 2)
        #expect(report.total.average == 100 && report.total[.total] == 200)
        #expect(report.total.costs == ["EUR": 0.5, "USD": 0.5])
        #expect(report.total.partial(.cached) && report.total.ratio(.cached) == nil)
        #expect(report.count(.model) == 3 && report.count(.agent) == 2)
        let results = report.rows(.model, query: "TEST")
        #expect(results.count == 2)
        let first = try #require(results.first?.totals)
        #expect(first.ratio(.cached) == 0.75 && first.ratio(.thought) == 0)
        #expect(first.ratio(.input) == 0.8 && first.ratio(.output) == 0.2)
        let missing = try #require(report.rows(.model, ascending: true).last)
        #expect(missing.totals[.total] == nil && missing.title == "other")
        #expect(report.rows(.agent, sort: .calls).first?.agent == .codex)
        var filtered = UsageTotals()
        for row in results { filtered.merge(row.totals) }
        #expect(filtered.calls == 2 && filtered[.input] == 160 && !filtered.partial(.input))
    }

    @Test func sortingUsesTheDisplayedRatio() {
        var small = sample(.agy).turn
        small.input = 50
        small.cachedRead = 45
        let report = UsageReport([sample(.codex), UsageSample(agent: .agy, turn: small)],
                                 period: .month, agents: [.agy, .codex], now: now)
        #expect(report.rows(.agent, sort: .cached).first?.agent == .codex)
        #expect(report.rows(.agent, sort: .cached, percent: true).first?.agent == .agy)
    }

    @Test func longHistoryAndEmptySelection() {
        let samples = [sample(.agy, offset: -800 * 86400), sample(.agy)]
        let report = UsageReport(samples, period: .all, agents: [.agy], now: now)
        #expect(report.trend.count <= 90)
        #expect(report.trend.compactMap(\.tokens).reduce(0, +) == 200)
        let empty = UsageReport(samples, period: .quarter, agents: [], now: now)
        #expect(empty.total.calls == 0 && empty.total.average == nil && empty.total[.total] == nil)
        #expect(empty.rows(.model).isEmpty)
    }
}
