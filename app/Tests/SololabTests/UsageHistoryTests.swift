import Foundation
import Testing
@testable import Sololab

struct UsageHistoryTests {
    @Test func scansLocalCountersWithoutDuplicatingSnapshotsOrArchives() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ contents: String) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        let now = Date.now
        let at = now.addingTimeInterval(-10).ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon))
        let counter = """
        {"timestamp":"\(at)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100},"last_token_usage":{"input_tokens":90,"cached_input_tokens":60,"output_tokens":10,"total_tokens":100}}}}
        """
        let codex = """
        {"type":"session_meta","payload":{"id":"c"}}
        {"type":"turn_context","payload":{"model":"gpt-5.4"}}
        \(counter)
        \(counter)
        {"payload":{"type":"task_complete","duration_ms":2500}}
        """
        try write("custom/sessions/a/b/c/log.jsonl", codex)
        try write("custom/archived_sessions/copy.jsonl", codex)
        try write(".gemini/antigravity-cli/brain/a/.system_generated/logs/transcript.jsonl", """
        {"type":"USER_INPUT","created_at":"\(at)"}
        {"type":"PLANNER_RESPONSE","created_at":"\(at)","model":"alpha","cache_read_tokens":45,"input_tokens":10,"output_tokens":5}
        """)
        let pi = """
        {"message":{"role":"assistant","stopReason":"aborted","timestamp":\(Int(now.timeIntervalSince1970 * 1000)),"usage":{"input":0,"output":0}}}
        {"message":{"role":"user"}}
        {"message":{"role":"toolResult"}}
        {"message":{"role":"assistant","model":"unknown","content":[{"type":"toolCall"}],"timestamp":\(Int(now.timeIntervalSince1970 * 1000)),"usage":{"input":3,"output":2,"cacheRead":10,"cacheWrite":4,"cost":{"total":0.01}}}}
        """
        try write("pi/x/log.jsonl", pi + "\n{")
        let env = ["CODEX_HOME": root.appending(path: "custom").path,
                   "PI_CODING_AGENT_SESSION_DIR": root.appending(path: "pi").path]
        let scanner = UsageScanner()
        let history = await scanner.scan(home: root, environment: env, now: now)
        #expect(history.incomplete == [.pi])
        #expect(history.samples.count == 3)
        #expect(history.merging(history.samples).count == 3)
        let report = UsageReport(history.samples, period: .all, agents: Set(Agent.allCases), now: now)
        #expect(report.total[.total] == 179)
        #expect(report.total[.input] == 162)
        #expect(report.total.billedCalls == 1)
        #expect(report.sessions.count == 3)
        #expect(report.total.cacheWrites == 4)
        #expect(report.total.activity.turns == 3)
        #expect(report.total.activity.tools == 1)
        #expect(report.total.activity.results == 1)
        #expect(report.total.activity.seconds == 2.5)
        #expect(report.rows(.model, query: "unknown").first?.totals.estimatedUSD == 0.01)
        try write("pi/x/log.jsonl", pi + "\n" + pi)
        let updated = await scanner.scan(home: root, environment: env, now: now)
        #expect(updated.samples.count == 4)
        #expect(updated.incomplete.isEmpty)
    }
}
