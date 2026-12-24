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

    @Test func panelAlignsLocalWeeksAndKeepsActivityWithoutTokenReports() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -29, to: today)!.timeIntervalSince(now)
        let samples = [sample(.agy), sample(.codex, offset: 1), sample(.codex, reported: false),
                       sample(.codex, offset: first), sample(.codex, offset: first - 1)]
        let panel = QuotaActivity(samples, agents: [.codex], now: now, calendar: calendar)
        #expect(panel.trend.count == 30 && panel.weeks.count == 40)
        #expect(panel.month.calls == 2 && panel.month[.total] == 100)
        #expect(panel.month.partial(.total))
        #expect(panel.trend.first?.totals[.total] == 100)
        #expect(panel.trend.last?.totals[.total] == nil)
        #expect(panel.weeks.last?[1].id == today)
        #expect(panel.weeks.last?[1].totals.calls == 1)
        #expect(panel.weeks.flatMap { $0 }.reduce(0) { $0 + $1.totals.calls } == 3)
        #expect(QuotaActivity(samples, now: now, calendar: calendar).month[.total] == 200)
    }

    @MainActor @Test func quotaMatchesSettingsForRealStoreUpdatesAndExtendedHistory() {
        let codex = Conversation("A", .codex, project: nil)
        let agy = Conversation("B", .agy, project: nil)
        let store = WorkbenchStore(chats: [codex, agy])
        codex.usage = [sample(.codex).turn, sample(.codex, offset: -250 * 86400).turn]
        agy.usage = [sample(.agy, offset: -86400, reported: false).turn]
        let samples = store.usageSamples
        let settings = UsageReport(samples, period: .month, agents: Set(UsageReport.agents), now: now)
        let panel = QuotaActivity(samples, now: now)
        #expect(panel.month[.total] == settings.total[.total])
        #expect(panel.month.calls == settings.total.calls && panel.month.calls == 2)
        #expect(panel.trend.map { $0.totals[.total] } == settings.trend.map(\.tokens))
        #expect(panel.weeks.joined().reduce(0) { $0 + $1.totals.calls } == 3)
        #expect(settings.rows(.day).count == 2)
        codex.usage[0].total = 200
        #expect(samples != store.usageSamples)
        #expect(QuotaActivity(store.usageSamples, now: now).month[.total] == 200)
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

    @Test func groupingPreservesUnknownValuesAndUsesReportedUSD() throws {
        let samples = [sample(.codex), sample(.codex, model: "other", reported: false), sample(.agy, currency: "EUR")]
        let report = UsageReport(samples, period: .month, agents: [.codex, .agy], now: now)
        #expect(report.total.calls == 3 && report.total.reported == 2)
        #expect(report.total.average == 100 && report.total[.total] == 200)
        #expect(report.total.estimatedUSD == 0.5 && report.total.billedCalls == 1)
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

    @Test func estimatesByModelWithoutChargingCachedOrReasoningTokensTwice() throws {
        let price = try #require(ModelPrice.lookup("gpt-6.3-astra"))
        var turn = sample(.codex, model: "gpt-6.3-astra").turn
        turn.input = 100_000
        turn.cachedRead = 80_000
        turn.output = 10_000
        turn.thought = 2_000
        turn.total = 110_000
        // 20k × $8 + 80k × $0.40 + 10k × $40, per million.
        #expect(price.estimateUSD(for: turn) == 0.592)
        turn.total = 112_000
        #expect(price.estimateUSD(for: turn) == 0.672)
        turn.thought = nil
        turn.cachedRead = nil
        #expect(price.estimateUSD(for: turn) == 1.2)
        turn.cachedRead = 100_001
        #expect(price.estimateUSD(for: turn) == nil)
        turn.cachedRead = 0
        turn.output = nil
        #expect(price.estimateUSD(for: turn) == nil)
        turn.input = 0
        turn.output = 0
        #expect(price.estimateUSD(for: turn) == 0)
    }

    @Test func modelAliasesMatchOnlyKnownVariants() {
        #expect(ModelPrice.lookup("google-ai-plan/gemini-4-neon#xhigh")?.cached == 0.15)
        #expect(ModelPrice.lookup("Gemini Neon (High)")?.output == 15)
        #expect(ModelPrice.lookup("gemini-4-carbon-medium")?.input == 4)
        #expect(ModelPrice.lookup("gemini-4-hydrogen-tiered-high")?.cached == 0.075)
        #expect(ModelPrice.lookup("Claude Opus 5.5")?.input == 4)
        #expect(ModelPrice.lookup("gpt-6-luna")?.cached == 0.01)
        #expect(ModelPrice.lookup("gpt-6.3-astra-unlisted") == nil)
        #expect(ModelPrice.lookup(nil) == nil)
    }

    @Test func estimatesAreFilteredAndSummedBeforeRounding() {
        let codex = sample(.codex, model: "gpt-6.3-astra", currency: "EUR")
        let agy = sample(.agy, model: "gemini-4-neon-high", currency: "EUR")
        let unknown = sample(.agy, model: "unlisted", currency: "EUR")
        let missing = sample(.codex, model: "gpt-6.3-astra", reported: false)
        let samples = [codex, agy, unknown, missing]
        let report = UsageReport(samples, period: .month, agents: [.codex, .agy], now: now)
        #expect(report.total.pricedCalls == 2 && report.total.calls == 4)
        #expect(report.total.estimatedUSD == Decimal(string: "0.001353"))
        #expect(report.rows(.model, query: "astra").first?.totals.estimatedUSD == Decimal(string: "0.000984"))
        #expect(report.rows(.model, query: "unlisted").first?.totals.estimatedUSD == nil)
        let filtered = UsageReport(samples, period: .week, agents: [.agy], now: now)
        #expect(filtered.total.estimatedUSD == Decimal(string: "0.000369"))
        for group in UsageGrouping.allCases {
            let subtotal = report.rows(group).reduce(into: UsageTotals()) { $0.merge($1.totals) }
            #expect(subtotal.estimatedUSD == report.total.estimatedUSD && subtotal.pricedCalls == 2)
        }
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
