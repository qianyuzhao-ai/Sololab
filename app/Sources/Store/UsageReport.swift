import Foundation
import SololabCore

enum UsagePeriod: Int, CaseIterable {
    case today = 1, week = 7, month = 30, quarter = 90, all = 0

    var title: String {
        switch self {
        case .today: "今日"
        case .all: "全部"
        default: "\(rawValue) 天"
        }
    }
}

enum UsageGrouping: String, CaseIterable {
    case model = "模型", agent = "CLI", day = "日期"
}

enum UsageColumn: String, CaseIterable {
    case input = "输入", cached = "缓存读取", output = "输出", thought = "推理", calls = "调用", total = "合计"

    var denominator: Self? {
        switch self {
        case .input, .output: .total
        case .cached: .input
        case .thought: .output
        case .calls, .total: nil
        }
    }
}

extension WorkbenchStore {
    func openUsageDatabase(at url: URL) {
        usageDatabaseURL = url
        do {
            let db = try UsageDatabase(url: url)
            var existing = snapshotSamples
            let active = Set(chats.map { $0.id.uuidString })
            for item in archivedLocalChats where !active.contains(item.chat.id) {
                let record = item.chat
                existing += record.usage.map {
                    UsageSample(agent: Agent(provider: record.provider), turn: $0, session: record.id)
                }
            }
            try db.save(existing, source: .snapshot)
            savedUsage = Dictionary(grouping: try db.load(.snapshot)) { $0.session! }
            usageDatabase = db
        } catch {
            storageError = "无法初始化用量数据库，请保留原始记录。\(error.localizedDescription)"
        }
    }

    func saveUsage(_ chat: Conversation) {
        let id = chat.id.uuidString
        guard let usageDatabase, chat.usage.count > (savedUsage[id]?.count ?? 0) else { return }
        let offset = savedUsage[id]?.count ?? 0
        let samples = chat.usage.dropFirst(offset).map { UsageSample(agent: chat.agent, turn: $0, session: id) }
        do {
            try usageDatabase.save(samples, source: .snapshot, firstIndex: offset)
            savedUsage[id, default: []] += samples
        } catch {
            usageSaved = false
            storageError = "无法保存用量，请保留原始记录。\(error.localizedDescription)"
        }
    }

    func refreshUsage(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      environment: [String: String] = ProcessInfo.processInfo.environment) async {
        guard !scanningUsage else { return }
        scanningUsage = true
        usageSaved = false
        defer { scanningUsage = false }
        do {
            if let usageDatabaseURL, usageDatabase == nil { openUsageDatabase(at: usageDatabaseURL) }
            for chat in chats { saveUsage(chat) }
            usageHistory = try await usageScanner.refresh(database: usageDatabaseURL, home: home, environment: environment)
            usageRevision += 1
            usageSaved = usageDatabase != nil && chats.allSatisfy {
                $0.usage.count <= (savedUsage[$0.id.uuidString]?.count ?? 0)
            }
        } catch {
            storageError = "无法更新用量数据库，请保留原始记录。\(error.localizedDescription)"
        }
    }

    var snapshotSamples: [UsageSample] {
        var retained = savedUsage
        var samples: [UsageSample] = []
        for chat in chats {
            let id = chat.id.uuidString
            let saved = retained.removeValue(forKey: id) ?? []
            samples += saved
            samples += chat.usage.dropFirst(saved.count).map { UsageSample(agent: chat.agent, turn: $0, session: id) }
        }
        for id in retained.keys.sorted() { samples += retained[id] ?? [] }
        return samples
    }

    var usageSamples: [UsageSample] { usageHistory.merging(snapshotSamples) }
}

struct UsageActivity: Equatable, Sendable {
    var turns = 0
    var users = 0
    var assistants = 0
    var results = 0
    var tools = 0
    var seconds: Double?

    mutating func merge(_ other: Self) {
        turns += other.turns
        users += other.users
        assistants += other.assistants
        results += other.results
        tools += other.tools
        if let duration = other.seconds { seconds = (seconds ?? 0) + duration }
    }
}

struct UsageSample: Equatable, Sendable {
    let agent: Agent
    let turn: TurnUsage
    var cacheWrite: UInt64?
    var session: String?
    var cumulative: UInt64?
    var activity = UsageActivity(turns: 1)
    var effort: String?
    var speed: String?
    var context: UInt64?
    var window: UInt64?
    var date: Date { Date(timeIntervalSince1970: turn.completedAt) }
}

struct UsageTotals {
    private(set) var calls = 0
    private(set) var activity = UsageActivity()
    private(set) var cacheWrites: Double?
    private(set) var pricedCalls = 0
    private(set) var billedCalls = 0
    private var costUSD: Decimal = 0
    var estimatedUSD: Decimal? { pricedCalls > 0 ? costUSD : nil }
    private var sums: [UsageColumn: Double] = [:]
    private var counts: [UsageColumn: Int] = [:]

    subscript(_ column: UsageColumn) -> Double? {
        column == .calls ? Double(calls) : sums[column]
    }

    var reported: Int { counts[.total, default: 0] }
    var average: Double? { self[.total].map { $0 / Double(reported) } }

    func partial(_ column: UsageColumn) -> Bool {
        guard let count = counts[column] else { return false }
        return count < calls
    }

    func ratio(_ column: UsageColumn) -> Double? {
        guard let base = column.denominator, let value = self[column], let divisor = self[base],
              divisor > 0, !partial(column), !partial(base) else { return nil }
        return value / divisor
    }

    mutating func add(_ sample: UsageSample, estimate: Decimal?) {
        let turn = sample.turn
        activity.merge(sample.activity)
        if let writes = sample.cacheWrite { cacheWrites = (cacheWrites ?? 0) + Double(writes) }
        calls += 1
        accumulate(.input, turn.input)
        accumulate(.cached, turn.cachedRead)
        accumulate(.output, turn.output)
        accumulate(.thought, turn.thought)
        accumulate(.total, turn.total)
        if let cost = turn.cost, cost.currency.uppercased() == "USD", cost.amount.isFinite, cost.amount >= 0 {
            costUSD += Decimal(cost.amount)
            pricedCalls += 1
            billedCalls += 1
        } else if let estimate {
            costUSD += estimate
            pricedCalls += 1
        }
    }

    private mutating func accumulate(_ column: UsageColumn, _ value: UInt64?) {
        guard let value else { return }
        sums[column, default: 0] += Double(value)
        counts[column, default: 0] += 1
    }

    mutating func merge(_ other: Self) {
        activity.merge(other.activity)
        if let writes = other.cacheWrites { cacheWrites = (cacheWrites ?? 0) + writes }
        calls += other.calls
        sums.merge(other.sums, uniquingKeysWith: +)
        counts.merge(other.counts, uniquingKeysWith: +)
        costUSD += other.costUSD
        pricedCalls += other.pricedCalls
        billedCalls += other.billedCalls
    }
}

struct UsageRow: Identifiable {
    enum Key: Hashable {
        case model(Agent, String)
        case agent(Agent)
        case day(String)
    }

    let id: Key
    let totals: UsageTotals

    var agent: Agent? {
        switch id {
        case .model(let agent, _), .agent(let agent): agent
        case .day: nil
        }
    }

    var title: String {
        switch id {
        case .model(_, let model): model
        case .agent(let agent): agent.rawValue
        case .day(let date): date
        }
    }
}

struct UsageReport {
    struct SessionKey: Hashable {
        let agent: Agent
        let session: String
        let day: Date
        let model: String
    }

    private(set) var sessions: [SessionKey: UsageTotals] = [:]

    struct Bucket: Identifiable {
        let id: Date
        let lastDay: Date
        var tokens: Double?
    }

    static let agents = Agent.allCases.filter(\.isACPIntegrated)
    private(set) var total = UsageTotals()
    private(set) var daily: [Date: UsageTotals] = [:]
    private(set) var trend: [Bucket] = []
    private var groups: [UsageGrouping: [UsageRow.Key: UsageTotals]] = [:]

    // The activity calendar can extend farther back than the selected reporting period.
    // Only daily counts and tokens from those earlier days are needed by the panel.
    init(_ samples: [UsageSample], period: UsagePeriod, agents: Set<Agent>, now: Date,
         calendar: Calendar = .current, activityStart: Date? = nil) {
        let dayFormat = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: 1 - period.rawValue, to: today) ?? today
        var first = today
        var buckets: [Date: Double] = [:]
        let unit: Calendar.Component = period == .today ? .hour : .day
        var rates: [String: ModelPrice?] = [:]
        for sample in samples where agents.contains(sample.agent) && sample.date <= now {
            let inPeriod = period == .all || sample.date >= cutoff
            guard inPeriod || sample.date >= (activityStart ?? cutoff) else { continue }
            let turn = sample.turn
            let day = calendar.startOfDay(for: sample.date)
            let model = turn.model ?? "未知模型"
            if rates[model] == nil { rates.updateValue(ModelPrice.lookup(model), forKey: model) }
            let estimate = inPeriod ? (rates[model] ?? nil)?.estimateUSD(for: turn, writes: sample.cacheWrite ?? 0) : nil
            daily[day, default: UsageTotals()].add(sample, estimate: estimate)
            guard inPeriod else { continue }
            first = min(first, day)
            total.add(sample, estimate: estimate)
            if let session = sample.session {
                let key = SessionKey(agent: sample.agent, session: session, day: day, model: model)
                sessions[key, default: UsageTotals()].add(sample, estimate: estimate)
            }
            groups[.model, default: [:]][.model(sample.agent, turn.model ?? "未知模型"), default: UsageTotals()].add(sample, estimate: estimate)
            groups[.agent, default: [:]][.agent(sample.agent), default: UsageTotals()].add(sample, estimate: estimate)
            if let tokens = turn.total, let start = calendar.dateInterval(of: unit, for: sample.date)?.start {
                buckets[start, default: 0] += Double(tokens)
            }
        }

        for (day, totals) in daily where period == .all || day >= cutoff {
            groups[.day, default: [:]][.day(day.formatted(dayFormat))] = totals
        }
        let start = period == .all ? first : cutoff
        guard let end = calendar.date(byAdding: .day, value: 1, to: today),
              let span = calendar.dateComponents([unit], from: start, to: end).value(for: unit) else { return }
        // Keep long histories legible and bounded, even if the workspace spans years.
        let step = max(1, Int(ceil(Double(span) / 90)))
        trend = stride(from: 0, to: span, by: step).compactMap { offset in
            guard let date = calendar.date(byAdding: unit, value: offset, to: start) else { return nil }
            let last = calendar.date(byAdding: unit, value: min(offset + step, span) - 1, to: start)
            return Bucket(id: date, lastDay: last ?? date)
        }
        for (date, tokens) in buckets {
            guard let offset = calendar.dateComponents([unit], from: start, to: date).value(for: unit),
                  trend.indices.contains(offset / step) else { continue }
            let i = offset / step
            trend[i].tokens = (trend[i].tokens ?? 0) + tokens
        }
    }

    func count(_ group: UsageGrouping) -> Int { groups[group]?.count ?? 0 }

    func rows(_ group: UsageGrouping, query: String = "", sort: UsageColumn? = .total,
              ascending: Bool = false, percent: Bool = false) -> [UsageRow] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (groups[group] ?? [:]).map { UsageRow(id: $0.key, totals: $0.value) }
            .filter { text.isEmpty || $0.title.localizedStandardContains(text) }
            .sorted { a, b in
                if let sort {
                    let ratio = percent && sort.denominator != nil
                    let lhs = ratio ? a.totals.ratio(sort) : a.totals[sort]
                    let rhs = ratio ? b.totals.ratio(sort) : b.totals[sort]
                    if lhs == nil || rhs == nil {
                        if lhs != rhs { return lhs != nil }
                    } else if let lhs, let rhs, lhs != rhs {
                        return ascending ? lhs < rhs : lhs > rhs
                    }
                }
                if a.title == b.title { return (a.agent?.rawValue ?? "") < (b.agent?.rawValue ?? "") }
                return sort == nil && !ascending ? a.title > b.title : a.title < b.title
            }
    }
}
