import Foundation
import SololabCore

struct UsageHistory: Sendable {
    var samples: [UsageSample] = []
    var incomplete: Set<Agent> = []

    // A single ACP round may cover many log entries. Never sum both sources
    // for the same provider and local day, even if adapter session IDs differ.
    func merging(_ snapshots: [UsageSample], calendar: Calendar = .current) -> [UsageSample] {
        guard !samples.isEmpty else { return snapshots }
        var covered: [Agent: Set<Date>] = [:]
        for sample in samples {
            covered[sample.agent, default: []].insert(calendar.startOfDay(for: sample.date))
        }
        return samples + snapshots.filter {
            covered[$0.agent]?.contains(calendar.startOfDay(for: $0.date)) != true
        }
    }
}

private typealias JSON = [String: Any]

private extension Dictionary where Key == String, Value == Any {
    func countValue(_ names: String...) -> UInt64? {
        for key in names {
            if let number = self[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                return UInt64(number.stringValue)
            }
        }
        return nil
    }
}

private struct SessionReader {
    let agent: Agent
    var session: String
    var model: String?
    var previous: UInt64?
    var effort: String?
    var speed: String?
    var start: Date?
    var pending = UsageActivity()
    var completion: UsageActivity?
    var incomplete = false

    mutating func parse(_ data: Data) -> UsageSample? {
        guard let line = try? JSONSerialization.jsonObject(with: data) as? JSON else {
            incomplete = true
            return nil
        }
        var activity = UsageActivity()
        var window: UInt64?
        let usage: JSON
        let date: Date
        switch agent {
        case .codex:
            guard let payload = line["payload"] as? JSON else { return nil }
            switch line["type"] as? String {
            case "session_meta":
                session = payload["id"] as? String ?? session
                return nil
            case "turn_context":
                model = payload["model"] as? String
                effort = payload["effort"] as? String
                speed = payload["service_tier"] as? String
                return nil
            default: break
            }
            if payload["type"] as? String == "task_complete" {
                completion = UsageActivity(turns: 1, seconds: payload.countValue("duration_ms").map { Double($0) / 1000 })
                return nil
            }
            guard payload["type"] as? String == "token_count",
                  let info = payload["info"] as? JSON,
                  let cumulative = info["total_token_usage"] as? JSON,
                  let total = cumulative.countValue("total_tokens", "totalTokens", "total"),
                  total != previous, let last = info["last_token_usage"] as? JSON,
                  let at = Self.timestamp(line["timestamp"]) else { return nil }
            window = info.countValue("model_context_window")
            previous = total
            usage = last
            date = at
        case .agy:
            if line["type"] as? String == "USER_INPUT" {
                start = Self.timestamp(line["created_at"])
                return nil
            }
            guard line["type"] as? String == "PLANNER_RESPONSE",
                  let at = Self.timestamp(line["created_at"]) else { return nil }
            date = at
            if let begin = start {
                activity.turns = 1
                activity.users = 1
                if at >= begin { activity.seconds = at.timeIntervalSince(begin) }
                start = nil
            }
            model = line["model"] as? String
            usage = line
        case .pi:
            if line["type"] as? String == "session" {
                session = line["id"] as? String ?? session
                return nil
            }
            guard let message = line["message"] as? JSON else { return nil }
            if message["role"] as? String == "user" {
                pending.users += 1
                pending.turns += 1
                return nil
            }
            if message["role"] as? String == "toolResult" {
                pending.results += 1
                return nil
            }
            guard message["role"] as? String == "assistant",
                  let at = message.countValue("timestamp"),
                  let counts = message["usage"] as? JSON else { return nil }
            date = Date(timeIntervalSince1970: Double(at) / 1000)
            model = message["model"] as? String
            activity = pending
            pending = UsageActivity()
            activity.assistants = 1
            activity.tools = (message["content"] as? [JSON])?.count { $0["type"] as? String == "toolCall" } ?? 0
            usage = counts
        case .grok: return nil
        }

        let read = usage.countValue("cacheRead", "cached_input_tokens", "cache_read_tokens", "cachedReadTokens")
        let write = usage.countValue("cacheWrite", "cache_write_input_tokens", "cacheCreationTokens")
        let thought = usage.countValue("reasoning", "reasoning_output_tokens", "thinking_tokens", "reasoningTokens")
        let raw = usage.countValue("input", "input_tokens", "inputTokens")
        let output = usage.countValue("output", "output_tokens", "outputTokens")
        let total = usage.countValue("total", "total_tokens", "totalTokens")
        let extra = agent == .codex ? [] : [read, agent == .pi ? write : nil].compactMap { $0 }
        var input = raw
        for count in extra {
            guard let value = UInt64(exactly: UInt128(input ?? 0) + UInt128(count)) else {
                incomplete = true
                return nil
            }
            input = value
        }
        let sum = UInt64(exactly: UInt128(input ?? 0) + UInt128(output ?? 0))
        guard let tokens = (total ?? 0) > 0 ? total : sum, tokens > 0 else { return nil }
        var cost: UsageCost?
        if let amount = (usage["cost"] as? JSON)?["total"] as? Double, amount.isFinite, amount >= 0 {
            cost = UsageCost(amount: amount, currency: "USD")
        }
        let turn = TurnUsage(completedAt: date.timeIntervalSince1970, model: model == "" ? nil : model,
                             input: input, cachedRead: read, output: output, thought: thought, total: tokens, cost: cost)
        return UsageSample(agent: agent, turn: turn, cacheWrite: write, session: session,
                           cumulative: previous, activity: activity, effort: effort, speed: speed,
                           context: agent == .agy ? nil : tokens, window: window)
    }

    static func timestamp(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
    }

    mutating func read(_ url: URL) throws -> [UsageSample] {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        guard let file = fdopen(fd, "r") else {
            close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        var buffer: UnsafeMutablePointer<CChar>?
        var size = 0
        defer { free(buffer); fclose(file) }
        var samples: [UsageSample] = []
        while true {
            let length = getline(&buffer, &size, file)
            guard length > 0, let buffer else { break }
            if agent == .codex && strstr(buffer, "\"token_count\"") == nil
                && strstr(buffer, "\"turn_context\"") == nil && strstr(buffer, "\"session_meta\"") == nil
                && strstr(buffer, "\"task_complete\"") == nil { continue }
            if agent == .agy && strstr(buffer, "\"PLANNER_RESPONSE\"") == nil
                && strstr(buffer, "\"USER_INPUT\"") == nil { continue }
            if let sample = autoreleasepool(invoking: {
                parse(Data(bytesNoCopy: buffer, count: length, deallocator: .none))
            }) { samples.append(sample) }
            if let completion {
                // Attribute completion to the final model call without inventing another call.
                if !samples.isEmpty, samples[samples.count - 1].activity.turns == 0 {
                    samples[samples.count - 1].activity = completion
                }
                self.completion = nil
            }
        }
        if ferror(file) != 0 { incomplete = true }
        return samples
    }
}

// Cache only normalized counters. No prompts, tool arguments or replies leave the parser.
actor UsageScanner {
    private struct Entry {
        let modified: Date
        let size: Int
        let samples: [UsageSample]
        let incomplete: Bool
    }
    private var cache: [URL: Entry] = [:]

    func refresh(database: URL?, home: URL, environment: [String: String]) throws -> UsageHistory {
        var history = scan(home: home, environment: environment)
        if let database {
            let db = try UsageDatabase(url: database)
            try db.save(history.samples, source: .log)
            history.samples = try db.load(.log)
        }
        return history
    }

    func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser,
              environment: [String: String] = ProcessInfo.processInfo.environment,
              now: Date = .now) -> UsageHistory {
        struct Counter: Hashable {
            let session: String
            let total: UInt64
        }
        var seen: Set<Counter> = []
        var result = UsageHistory()
        var next: [URL: Entry] = [:]
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -280, to: calendar.startOfDay(for: now))!
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                        .contentModificationDateKey, .fileSizeKey]
        func visit(_ url: URL, _ agent: Agent, depth: Int, session: String? = nil) {
            do {
                let info = try url.resourceValues(forKeys: keys)
                guard info.isSymbolicLink != true else { return }
                if info.isDirectory == true {
                    guard depth >= 0 else { return }
                    for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) {
                        if agent == .agy {
                            if depth == 3 { visit(child, agent, depth: 2, session: child.lastPathComponent) }
                            if depth == 2 && child.lastPathComponent == ".system_generated" {
                                visit(child, agent, depth: 1, session: session)
                            }
                            if depth == 1 && child.lastPathComponent == "logs" {
                                visit(child, agent, depth: 0, session: session)
                            }
                            if depth == 0 && child.lastPathComponent == "transcript.jsonl" {
                                visit(child, agent, depth: -1, session: session)
                            }
                        } else {
                            visit(child, agent, depth: depth - 1)
                        }
                    }
                    return
                }
                guard info.isRegularFile == true, url.pathExtension == "jsonl",
                      agent != .agy || depth == -1, let modified = info.contentModificationDate,
                      modified >= cutoff.addingTimeInterval(-172800), let size = info.fileSize else { return }
                let entry: Entry
                if let old = cache[url], old.modified == modified, old.size == size {
                    entry = old
                } else {
                    var reader = SessionReader(agent: agent, session: session ?? url.deletingPathExtension().lastPathComponent)
                    let samples = try reader.read(url)
                    entry = Entry(modified: modified, size: size, samples: samples, incomplete: reader.incomplete)
                }
                next[url] = entry
                if entry.incomplete { result.incomplete.insert(agent) }
                for sample in entry.samples where sample.date >= cutoff && sample.date <= now {
                    if let total = sample.cumulative, let id = sample.session,
                       !seen.insert(Counter(session: id, total: total)).inserted { continue }
                    result.samples.append(sample)
                }
            } catch CocoaError.fileReadNoSuchFile {
                // CLI not installed or session has no transcript.
            } catch {
                result.incomplete.insert(agent)
            }
        }
        func directory(_ key: String, _ fallback: URL) -> URL {
            guard let path = environment[key], !path.isEmpty else { return fallback }
            return URL(filePath: path)
        }
        let codex = directory("CODEX_HOME", home.appending(path: ".codex"))
        for folder in ["sessions", "archived_sessions"] {
            visit(codex.appending(path: folder), .codex, depth: 3)
        }
        let pi = directory("PI_CODING_AGENT_DIR", home.appending(path: ".pi/agent"))
        visit(directory("PI_CODING_AGENT_SESSION_DIR", pi.appending(path: "sessions")), .pi, depth: 1)
        visit(home.appending(path: ".gemini/antigravity-cli/brain"), .agy, depth: 3)
        cache = next
        return result
    }
}
