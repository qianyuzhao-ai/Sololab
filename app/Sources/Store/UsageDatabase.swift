import Foundation
import SQLite3
import SololabCore

/// Independent of the workspace chat tables. Only normalized usage fields cross this boundary.
final class UsageDatabase {
    enum Source: Int32 { case snapshot, log }
    private let db: OpaquePointer

    init(url: URL) throws {
        var handle: OpaquePointer?
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + url.lastPathComponent
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let handle else {
            let reason = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            throw NSError(domain: "Sololab.Usage", code: Int(SQLITE_CANTOPEN),
                          userInfo: [NSLocalizedDescriptionKey: reason])
        }
        db = handle
        sqlite3_busy_timeout(db, 1500)
        try execute("""
            CREATE TABLE IF NOT EXISTS samples (
              source INTEGER NOT NULL, agent TEXT NOT NULL, session TEXT NOT NULL,
              event TEXT NOT NULL, occurrence INTEGER NOT NULL,
              completed REAL NOT NULL, model TEXT, input INTEGER, cached INTEGER, output INTEGER,
              thought INTEGER, total INTEGER, amount REAL, currency TEXT, written INTEGER,
              cumulative INTEGER, turns INTEGER, users INTEGER, assistants INTEGER,
              results INTEGER, tools INTEGER, seconds REAL, effort TEXT, speed TEXT,
              context INTEGER, window INTEGER,
              PRIMARY KEY(source, agent, session, event, occurrence)
            ) WITHOUT ROWID
            """)
    }

    deinit { sqlite3_close(db) }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else {
            throw NSError(domain: "Sololab.Usage", code: Int(code),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func execute(_ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        guard let statement else { throw CocoaError(.fileReadCorruptFile) }
        return statement
    }

    // Codex repeats cumulative counters. Other providers can legitimately make
    // multiple calls in one millisecond, so retain their occurrence within the session.
    private struct Event: Hashable {
        let agent: Agent
        let session: String
        let id: String
    }

    func save(_ samples: [UsageSample], source: Source, firstIndex: Int = 0) throws {
        guard !samples.isEmpty else { return }
        let statement = try prepare("""
            INSERT INTO samples VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT DO UPDATE SET turns=excluded.turns, seconds=excluded.seconds
            WHERE excluded.turns > samples.turns
               OR (samples.seconds IS NULL AND excluded.seconds IS NOT NULL)
            """)
        defer { sqlite3_finalize(statement) }
        func bind(_ column: Int32, _ value: String?) throws {
            if let value {
                try check(sqlite3_bind_text(statement, column, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
            }
        }
        func number(_ column: Int32, _ value: UInt64?) throws {
            if let value { try check(sqlite3_bind_int64(statement, column, Int64(bitPattern: value))) }
        }
        var counts: [Event: Int64] = [:]
        var offsets: [String: Int] = [:]
        try execute("BEGIN IMMEDIATE")
        do {
            for sample in samples {
                let turn = sample.turn
                guard let session = sample.session, turn.completedAt.isFinite else { throw CocoaError(.fileWriteUnknown) }
                let id: String
                if source == .snapshot {
                    // ACP usage is an append-only array per local chat. Its index survives
                    // timestamp rounding when the workspace is restored from JSON.
                    let index = offsets[session, default: firstIndex]
                    offsets[session] = index + 1
                    id = "a\(index)"
                } else {
                    id = sample.cumulative.map { "c\($0)" } ?? "t\(turn.completedAt.bitPattern)"
                }
                let event = Event(agent: sample.agent, session: session, id: id)
                let ordinal = counts[event, default: 0]
                counts[event] = ordinal + 1
                try check(sqlite3_reset(statement))
                try check(sqlite3_clear_bindings(statement))
                try check(sqlite3_bind_int(statement, 1, source.rawValue))
                try bind(2, sample.agent.rawValue)
                try bind(3, session)
                try bind(4, id)
                try check(sqlite3_bind_int64(statement, 5, ordinal))
                try check(sqlite3_bind_double(statement, 6, turn.completedAt))
                try bind(7, turn.model)
                try number(8, turn.input)
                try number(9, turn.cachedRead)
                try number(10, turn.output)
                try number(11, turn.thought)
                try number(12, turn.total)
                if let cost = turn.cost {
                    try check(sqlite3_bind_double(statement, 13, cost.amount))
                    try bind(14, cost.currency)
                }
                try number(15, sample.cacheWrite)
                try number(16, sample.cumulative)
                let a = sample.activity
                for (index, count) in [a.turns, a.users, a.assistants, a.results, a.tools].enumerated() {
                    try check(sqlite3_bind_int64(statement, Int32(index + 17), Int64(count)))
                }
                if let seconds = a.seconds { try check(sqlite3_bind_double(statement, 22, seconds)) }
                try bind(23, sample.effort)
                try bind(24, sample.speed)
                try number(25, sample.context)
                try number(26, sample.window)
                let code = sqlite3_step(statement)
                if code != SQLITE_DONE { try check(code) }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func load(_ source: Source) throws -> [UsageSample] {
        let row = try prepare("SELECT * FROM samples WHERE source=? ORDER BY agent, session, completed, occurrence")
        defer { sqlite3_finalize(row) }
        try check(sqlite3_bind_int(row, 1, source.rawValue))
        func text(_ i: Int32) -> String? { sqlite3_column_text(row, i).map { String(cString: $0) } }
        func value(_ i: Int32) -> UInt64? {
            sqlite3_column_type(row, i) == SQLITE_NULL ? nil : UInt64(bitPattern: sqlite3_column_int64(row, i))
        }
        func count(_ i: Int32) -> Int { Int(sqlite3_column_int64(row, i)) }
        func real(_ i: Int32) -> Double? {
            sqlite3_column_type(row, i) == SQLITE_NULL ? nil : sqlite3_column_double(row, i)
        }
        var samples: [UsageSample] = []
        while true {
            let code = sqlite3_step(row)
            if code == SQLITE_DONE { return samples }
            if code != SQLITE_ROW { try check(code) }
            guard let name = text(1), let agent = Agent(rawValue: name), let session = text(2),
                  let completed = real(5) else { throw CocoaError(.fileReadCorruptFile) }
            var cost: UsageCost?
            if let amount = real(12), let currency = text(13) { cost = UsageCost(amount: amount, currency: currency) }
            let turn = TurnUsage(completedAt: completed, model: text(6), input: value(7), cachedRead: value(8),
                                 output: value(9), thought: value(10), total: value(11), cost: cost)
            let activity = UsageActivity(turns: count(16), users: count(17), assistants: count(18),
                                         results: count(19), tools: count(20), seconds: real(21))
            samples.append(UsageSample(agent: agent, turn: turn, cacheWrite: value(14), session: session,
                                       cumulative: value(15), activity: activity, effort: text(22), speed: text(23),
                                       context: value(24), window: value(25)))
        }
    }
}
