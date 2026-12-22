import Foundation
import SololabCore

/// USD per million text tokens, standard tier (2026-12-22).
/// ACP rounds can span multiple requests. Their aggregate length cannot establish
/// whether a single request crossed a provider's long-context threshold.
struct ModelPrice {
    let input: Decimal
    let cached: Decimal
    let output: Decimal

    static func lookup(_ model: String?) -> Self? {
        guard let model else { return nil }
        var id = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        id = id.split(whereSeparator: { " ()#·-".contains($0) }).joined(separator: "-")
        // Only strip known effort tags. A different model with a common prefix may cost more.
        if let suffix = id.split(separator: "-").last,
           ["minimal", "low", "medium", "high", "xhigh", "max"].contains(suffix) {
            id = String(id.dropLast(suffix.count + 1))
            if id.hasSuffix("-tiered") { id.removeLast("-tiered".count) }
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
            return Self(input: 4, cached: 0.20, output: 20)
        case "claude-sonnet-5-5", "claude-sonnet-5.5", "claude-sonnet-5-6", "claude-sonnet-5.6":
            return Self(input: 2, cached: 0.10, output: 10)
        default: return nil
        }
    }

    func estimateUSD(for turn: TurnUsage) -> Decimal? {
        guard let inputs = turn.input, let outputs = turn.output else { return nil }
        let reads = turn.cachedRead ?? 0
        guard reads <= inputs else { return nil }
        // Reasoning normally belongs to output. Only add it when the reported
        // total explicitly accounts for it outside input and output.
        var outputTokens = Decimal(outputs)
        if let thought = turn.thought, let total = turn.total,
           Decimal(total) == Decimal(inputs) + outputTokens + Decimal(thought) {
            outputTokens += Decimal(thought)
        }
        let inputCost = Decimal(inputs - reads) * input + Decimal(reads) * cached
        return (inputCost + outputTokens * output) / 1_000_000
    }
}
