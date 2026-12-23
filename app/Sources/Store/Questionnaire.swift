import Foundation
import SololabCore

struct QuestionDraft {
    var selected: Set<Int> = []
    var usesOther = false
    var other = ""

    mutating func toggle(_ index: Int, multiple: Bool) {
        if multiple {
            if !selected.insert(index).inserted { selected.remove(index) }
        } else {
            selected = [index]
            usesOther = false
        }
    }

    mutating func toggleOther(multiple: Bool) {
        if multiple {
            usesOther.toggle()
        } else {
            selected.removeAll()
            usesOther = true
        }
    }

    func answer(for item: QuestionPromptItem) -> String? {
        var parts = item.options.indices.filter(selected.contains).map { item.options[$0] }
        if usesOther || item.options.isEmpty {
            let text = other.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            parts.append(text)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

struct ParsedOptionDisplay: Equatable, Sendable {
    let title: String
    let isRecommended: Bool
}

enum QuestionnaireKey: Equatable, Sendable {
    case digit(Int)
    case previousPage
    case nextPage
    case confirmOrSubmit
    case escape
}

enum QuestionnaireKeyOutcome: Equatable, Sendable {
    case unhandled
    case handled
    case focusOther(Bool)
    case submit(String)
}

enum Questionnaire {
    private static let recommendationMarkers: [String] = [
        "(recommended)",
        "[recommended]",
        "（推荐）",
        "[推荐]",
        "(推荐)"
    ]

    static func parseOption(_ raw: String) -> ParsedOptionDisplay {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedOptionDisplay(title: raw, isRecommended: false)
        }
        let lower = trimmed.lowercased()
        for marker in recommendationMarkers {
            if lower.hasPrefix(marker) {
                var rest = String(trimmed.dropFirst(marker.count))
                    .trimmingCharacters(in: .whitespaces)
                for sep in [":", "：", "-", "—", "·"] where rest.hasPrefix(sep) {
                    rest = String(rest.dropFirst(sep.count)).trimmingCharacters(in: .whitespaces)
                }
                if !rest.isEmpty {
                    return ParsedOptionDisplay(title: rest, isRecommended: true)
                }
            }
            if lower.hasSuffix(marker) {
                var rest = String(trimmed.dropLast(marker.count))
                    .trimmingCharacters(in: .whitespaces)
                for sep in ["-", "—", "·"] where rest.hasSuffix(sep) {
                    rest = String(rest.dropLast(sep.count)).trimmingCharacters(in: .whitespaces)
                }
                if !rest.isEmpty {
                    return ParsedOptionDisplay(title: rest, isRecommended: true)
                }
            }
        }
        return ParsedOptionDisplay(title: trimmed, isRecommended: false)
    }

    static func handleKey(
        _ key: QuestionnaireKey,
        items: [QuestionPromptItem],
        page: inout Int,
        drafts: inout [Int: QuestionDraft],
        editingOther: Bool
    ) -> QuestionnaireKeyOutcome {
        guard !items.isEmpty, items.indices.contains(page) else {
            return .unhandled
        }
        if editingOther {
            if key == .escape {
                return .focusOther(false)
            }
            return .unhandled
        }

        let item = items[page]
        switch key {
        case .escape:
            return .unhandled
        case let .digit(number):
            guard (1...9).contains(number) else { return .unhandled }
            let index = number - 1
            if index < item.options.count {
                drafts[page, default: QuestionDraft()].toggle(index, multiple: item.multiSelect)
                return .handled
            }
            if !item.options.isEmpty && index == item.options.count {
                drafts[page, default: QuestionDraft()].toggleOther(multiple: item.multiSelect)
                return .focusOther(drafts[page]?.usesOther == true)
            }
            return .unhandled
        case .previousPage:
            guard page > 0 else { return .unhandled }
            page -= 1
            return .handled
        case .nextPage:
            guard page + 1 < items.count,
                  drafts[page]?.answer(for: item) != nil else {
                return .unhandled
            }
            page += 1
            return .handled
        case .confirmOrSubmit:
            if page + 1 < items.count {
                guard drafts[page]?.answer(for: item) != nil else {
                    return .unhandled
                }
                page += 1
                return .handled
            }
            guard let msg = message(for: items, drafts: drafts) else {
                return .unhandled
            }
            return .submit(msg)
        }
    }

    static func message(for items: [QuestionPromptItem], drafts: [Int: QuestionDraft]) -> String? {
        guard !items.isEmpty else { return nil }
        var lines: [String] = []
        for (i, item) in items.enumerated() {
            guard let answer = drafts[i]?.answer(for: item) else { return nil }
            let indented = answer.components(separatedBy: .newlines).joined(separator: "\n  ")
            lines.append("A\(i + 1): \(indented)")
        }
        return lines.joined(separator: "\n")
    }

    static func restore(_ reply: String, into items: inout [QuestionPromptItem]) {
        let lines = reply.components(separatedBy: .newlines)
        var answers: [String] = []
        for line in lines {
            if line.hasPrefix("  "), !answers.isEmpty {
                answers[answers.count - 1] += "\n" + line.dropFirst(2)
                continue
            }
            let prefix = "A\(answers.count + 1): "
            guard line.hasPrefix(prefix), line.count > prefix.count else { return }
            answers.append(String(line.dropFirst(prefix.count)))
        }
        guard answers.count == items.count else { return }
        for i in items.indices { items[i].answer = answers[i] }
    }
}
