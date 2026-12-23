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

enum Questionnaire {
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
