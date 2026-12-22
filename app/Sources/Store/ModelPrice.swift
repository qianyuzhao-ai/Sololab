import Foundation
import SololabCore

/// USD per million text tokens, standard tier (2026-12-22).
/// ACP rounds can span multiple requests. Their aggregate length cannot establish
/// whether a single request crossed a provider's long-context threshold.
struct ModelPrice {
    let input: Decimal
    let cached: Decimal
    let output: Decimal
    var write: Decimal?
    var cacheWrite: Decimal { write ?? input }

    // Ordered family fallbacks from Sololab-Rust pricing.ts. Exact local rates take precedence.
    private static let rules: [(NSRegularExpression, ModelPrice)] = [

        (try! NSRegularExpression(pattern: #"gpt-[56](?:\.\d+)?[-.]pro\b"#), Self(input: 15, cached: 1.5, output: 120)),
        (try! NSRegularExpression(pattern: #"gpt-[56](?:\.\d+)?[-.]nano\b"#), Self(input: 0.05, cached: 0.005, output: 0.4)),
        (try! NSRegularExpression(pattern: #"gpt-[56](?:\.\d+)?[-.]mini\b"#), Self(input: 0.25, cached: 0.025, output: 2.0)),
        (try! NSRegularExpression(pattern: #"codex[-.]mini\b"#), Self(input: 1.5, cached: 0.375, output: 6.0)),
        (try! NSRegularExpression(pattern: #"gpt-5\.[2-9](?:[-.]codex)?\b|gpt-5(?:[-.]\d+)?[-.]codex\b"#), Self(input: 1.75, cached: 0.175, output: 14.0)),
        (try! NSRegularExpression(pattern: #"^gpt-[56](?:\.\d+)?$"#), Self(input: 1.25, cached: 0.125, output: 10.0)),
        (try! NSRegularExpression(pattern: #"gpt-4\.1[-.]nano\b"#), Self(input: 0.1, cached: 0.025, output: 0.4)),
        (try! NSRegularExpression(pattern: #"gpt-4\.1[-.]mini\b"#), Self(input: 0.4, cached: 0.1, output: 1.6)),
        (try! NSRegularExpression(pattern: #"gpt-4\.1\b"#), Self(input: 2.0, cached: 0.5, output: 8.0)),
        (try! NSRegularExpression(pattern: #"gpt-4o[-.]mini\b"#), Self(input: 0.15, cached: 0.075, output: 0.6)),
        (try! NSRegularExpression(pattern: #"gpt-4o\b"#), Self(input: 2.5, cached: 1.25, output: 10.0)),
        (try! NSRegularExpression(pattern: #"\bo3[-.]pro\b"#), Self(input: 20.0, cached: 5.0, output: 80.0)),
        (try! NSRegularExpression(pattern: #"\bo[34][-.]mini\b"#), Self(input: 1.1, cached: 0.275, output: 4.4)),
        (try! NSRegularExpression(pattern: #"\bo3\b"#), Self(input: 2.0, cached: 0.5, output: 8.0)),
        (try! NSRegularExpression(pattern: #"\bo1[-.]pro\b"#), Self(input: 150.0, cached: 75.0, output: 600.0)),
        (try! NSRegularExpression(pattern: #"\bo1[-.]mini\b"#), Self(input: 1.1, cached: 0.55, output: 4.4)),
        (try! NSRegularExpression(pattern: #"\bo1\b"#), Self(input: 15.0, cached: 7.5, output: 60.0)),
        (try! NSRegularExpression(pattern: #"claude[-.]opus[-.]5|claude[-.]5(?:\.\d+)?[-.]opus"#), Self(input: 4.0, cached: 0.4, output: 20.0, write: 5.0)),
        (try! NSRegularExpression(pattern: #"claude[-.]opus[-.]4[-.][5-9]|claude[-.]4[-.][5-9][-.]opus"#), Self(input: 5.0, cached: 0.5, output: 25.0, write: 6.25)),
        (try! NSRegularExpression(pattern: #"claude[-.]opus|opus[-.]4\b|claude[-.]3[-.]opus"#), Self(input: 15.0, cached: 1.5, output: 75.0, write: 18.75)),
        (try! NSRegularExpression(pattern: #"claude[-.]sonnet[-.]5|claude[-.]5(?:\.\d+)?[-.]sonnet"#), Self(input: 2.0, cached: 0.2, output: 10.0, write: 2.5)),
        (try! NSRegularExpression(pattern: #"claude[-.]sonnet|claude[-.]3[-.][57][-.]sonnet|claude[-.]4(?:\.\d+)?[-.]sonnet"#), Self(input: 3.0, cached: 0.3, output: 15.0, write: 3.75)),
        (try! NSRegularExpression(pattern: #"claude[-.]haiku[-.]5|claude[-.]5(?:\.\d+)?[-.]haiku"#), Self(input: 0.1, cached: 0.01, output: 0.5, write: 0.125)),
        (try! NSRegularExpression(pattern: #"claude[-.]haiku[-.]4|claude[-.]4(?:\.\d+)?[-.]haiku"#), Self(input: 1.0, cached: 0.1, output: 5.0, write: 1.25)),
        (try! NSRegularExpression(pattern: #"claude[-.]haiku|claude[-.]3[-.]5[-.]haiku"#), Self(input: 0.8, cached: 0.08, output: 4.0, write: 1.0)),
        (try! NSRegularExpression(pattern: #"gemini[-.][\d.]+[-.]flash[-.]lite|gemini[-.]4[-.]hydrogen|\bhydrogen\b"#), Self(input: 0.1, cached: 0.025, output: 0.4)),
        (try! NSRegularExpression(pattern: #"gemini[-.]2\.0[-.]flash\b"#), Self(input: 0.1, cached: 0.025, output: 0.4)),
        (try! NSRegularExpression(pattern: #"gemini[-.][\d.]+[-.]flash|gemini[-.]flash|gemini[-.]4[-.]carbon|\bcarbon\b"#), Self(input: 0.3, cached: 0.075, output: 2.5)),
        (try! NSRegularExpression(pattern: #"gemini[-.][\d.]+[-.]pro|gemini[-.]pro|gemini[-.]4[-.]neon|\bneon\b|orchestrator"#), Self(input: 1.25, cached: 0.3125, output: 10.0)),
        (try! NSRegularExpression(pattern: #"grok[-.]4(?:\.\d+)?[-.]fast|grok[-.]code[-.]fast"#), Self(input: 0.2, cached: 0.05, output: 0.5)),
        (try! NSRegularExpression(pattern: #"grok[-.]4\.[6-9]"#), Self(input: 2.0, cached: 0.5, output: 6.0)),
        (try! NSRegularExpression(pattern: #"grok[-.]4\.[2-5]"#), Self(input: 1.25, cached: 0.2, output: 2.5)),
        (try! NSRegularExpression(pattern: #"grok[-.]4"#), Self(input: 3.0, cached: 0.75, output: 15.0)),
        (try! NSRegularExpression(pattern: #"grok[-.]3[-.]mini"#), Self(input: 0.3, cached: 0.075, output: 0.5)),
        (try! NSRegularExpression(pattern: #"grok[-.]3"#), Self(input: 3.0, cached: 0.75, output: 15.0)),
        (try! NSRegularExpression(pattern: #"deepseek[-.]v4[-.]pro"#), Self(input: 1.32, cached: 0.044, output: 3.96)),
        (try! NSRegularExpression(pattern: #"deepseek[-.](?:reasoner|r1|r2)"#), Self(input: 0.55, cached: 0.14, output: 2.19)),
        (try! NSRegularExpression(pattern: #"deepseek[-.](?:chat|v[34])"#), Self(input: 0.28, cached: 0.028, output: 0.42)),
        (try! NSRegularExpression(pattern: #"qwen[\d.]*[-.]coder"#), Self(input: 0.3, cached: 0.06, output: 1.2)),
        (try! NSRegularExpression(pattern: #"qwen[\d.]*"#), Self(input: 0.4, cached: 0.08, output: 1.6)),
        (try! NSRegularExpression(pattern: #"kimi[-.]k2"#), Self(input: 0.6, cached: 0.15, output: 2.5)),
        (try! NSRegularExpression(pattern: #"glm[-.]4"#), Self(input: 0.6, cached: 0.11, output: 2.2)),
        (try! NSRegularExpression(pattern: #"minimax"#), Self(input: 0.3, cached: 0.06, output: 1.2)),
    ]

    static func lookup(_ model: String?) -> Self? {
        guard let model else { return nil }
        var id = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: "/").last.map(String.init) ?? ""
        id = id.split(whereSeparator: { " ()#·-_".contains($0) }).joined(separator: "-")
        // Only strip known effort tags. A different model with a common prefix may cost more.
        if let suffix = id.split(separator: "-").last,
           ["minimal", "low", "medium", "high", "xhigh", "max"].contains(suffix) {
            id = String(id.dropLast(suffix.count + 1))
            if id.hasSuffix("-tiered") { id.removeLast("-tiered".count) }
        }
        if id.range(of: #":free\b|-free-tier\b"#, options: .regularExpression) != nil {
            return Self(input: 0, cached: 0, output: 0)
        }
        switch id {
        // https://developers.openai.com/api/docs/pricing
        case "gpt-6.3-astra", "gpt-6.2-astra", "6.3-astra", "6.2-astra":
            return Self(input: 8, cached: 0.40, output: 40)
        case "gpt-6.2-sol", "gpt-6.1-sol", "6.2-sol", "6.1-sol":
            return Self(input: 2, cached: 0.10, output: 10)
        case "gpt-6.1-terra", "6.1-terra":
            return Self(input: 1, cached: 0.05, output: 5)
        case "gpt-6-luna", "6-luna":
            return Self(input: 0.10, cached: 0.01, output: 0.50)
        case "gpt-5.5": return Self(input: 5, cached: 0.5, output: 30)
        case "gpt-5.4": return Self(input: 2.5, cached: 0.25, output: 15)
        case "gpt-5.4-mini": return Self(input: 0.75, cached: 0.075, output: 4.5)
        case "gpt-5.3-codex": return Self(input: 1.75, cached: 0.175, output: 14)

        // https://aistudio.google.com/docs/pricing
        case "gemini-4-carbon", "gemini-carbon":
            return Self(input: 4, cached: 0.20, output: 20)
        case "gemini-4-neon", "gemini-neon":
            return Self(input: 3, cached: 0.15, output: 15)
        case "gemini-4-hydrogen", "gemini-hydrogen":
            return Self(input: 1.50, cached: 0.075, output: 7.50)

        // https://platform.claude.com/docs/en/about-claude/pricing
        case "claude-opus-5-5", "claude-opus-5.5", "claude-opus-5-6", "claude-opus-5.6":
            return Self(input: 4, cached: 0.20, output: 20, write: 5)
        case "claude-sonnet-5-5", "claude-sonnet-5.5", "claude-sonnet-5-6", "claude-sonnet-5.6":
            return Self(input: 2, cached: 0.10, output: 10, write: 2.5)
        default:
            let range = NSRange(id.startIndex..., in: id)
            return rules.first { $0.0.firstMatch(in: id, range: range) != nil }?.1
        }
    }

    func estimateUSD(for turn: TurnUsage, writes: UInt64 = 0) -> Decimal? {
        guard let inputs = turn.input, let outputs = turn.output else { return nil }
        let reads = turn.cachedRead ?? 0
        guard reads <= inputs else { return nil }
        let written = min(inputs - reads, writes)
        var outputTokens = Decimal(outputs)
        if let thought = turn.thought, let total = turn.total {
            let excess = Decimal(total) - Decimal(inputs) - outputTokens
            outputTokens += min(Decimal(thought), max(0, excess))
        }
        let regular = Decimal(inputs - reads - written) * input
        let inputCost = regular + Decimal(reads) * cached + Decimal(written) * cacheWrite
        return (inputCost + outputTokens * output) / 1_000_000
    }
}
