import Foundation
import SwiftUI

enum MarkdownTableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}

struct MarkdownListItem: Equatable, Sendable {
    let indentLevel: Int
    let ordinal: Int?
    let checkbox: Bool?
    let text: String
}

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case codeFence(language: String, code: String, isClosed: Bool)
    case list(items: [MarkdownListItem])
    case blockquote(text: String)
    case table(headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    case thematicBreak
}

enum MarkdownBlockParser {
    @MainActor private static var frozenCache: [Int: (source: String, blocks: [MarkdownBlock])] = [:]

    @MainActor static func cachedBlocks(for raw: String, isStreaming: Bool) -> [MarkdownBlock] {
        if isStreaming {
            return parse(raw)
        }
        let key = raw.hashValue
        if let hit = frozenCache[key], hit.source == raw {
            return hit.blocks
        }
        let blocks = parse(raw)
        if frozenCache.count >= 256 {
            frozenCache.removeAll(keepingCapacity: true)
        }
        frozenCache[key] = (raw, blocks)
        return blocks
    }

    static func parse(_ raw: String) -> [MarkdownBlock] {
        guard !raw.isEmpty else { return [] }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(text: joined))
            }
            paragraphBuffer.removeAll(keepingCapacity: true)
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Blank line
            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            // 2. Fenced code block (``` or ~~~), tolerant of unclosed streaming fences
            if let fence = parseFenceOpening(trimmed) {
                flushParagraph()
                var codeLines: [String] = []
                var closed = false
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if isFenceClosing(candidate, marker: fence.marker, minCount: fence.count) {
                        closed = true
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                blocks.append(.codeFence(
                    language: fence.language,
                    code: codeLines.joined(separator: "\n"),
                    isClosed: closed
                ))
                continue
            }

            // 3. ATX Heading (# .. ####)
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            // 4. Thematic break (---, ***, ___)
            if isThematicBreak(trimmed) {
                flushParagraph()
                blocks.append(.thematicBreak)
                index += 1
                continue
            }

            // 5. Pipe table (header row + delimiter row)
            if index + 1 < lines.count,
               trimmed.contains("|"),
               let alignments = parseTableDelimiter(lines[index + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableRow(trimmed, expectedColumns: alignments.count)
                if !headers.isEmpty {
                    flushParagraph()
                    var rows: [[String]] = []
                    index += 2
                    while index < lines.count {
                        let rowTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                        if rowTrimmed.isEmpty || !rowTrimmed.contains("|") || parseFenceOpening(rowTrimmed) != nil {
                            break
                        }
                        rows.append(splitTableRow(rowTrimmed, expectedColumns: alignments.count))
                        index += 1
                    }
                    blocks.append(.table(headers: headers, alignments: alignments, rows: rows))
                    continue
                }
            }

            // 6. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while index < lines.count {
                    let qTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var stripped = String(qTrimmed.dropFirst())
                    if stripped.hasPrefix(" ") { stripped.removeFirst() }
                    quoteLines.append(stripped)
                    index += 1
                }
                blocks.append(.blockquote(text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 7. List (unordered, ordered, task list)
            if parseListLine(line) != nil {
                flushParagraph()
                var items: [MarkdownListItem] = []
                while index < lines.count {
                    let currentLine = lines[index]
                    let currentTrimmed = currentLine.trimmingCharacters(in: .whitespaces)
                    if currentTrimmed.isEmpty { break }
                    if let parsedItem = parseListLine(currentLine) {
                        items.append(parsedItem)
                        index += 1
                    } else if !items.isEmpty && currentLine.hasPrefix("  ") {
                        let prev = items.removeLast()
                        items.append(MarkdownListItem(
                            indentLevel: prev.indentLevel,
                            ordinal: prev.ordinal,
                            checkbox: prev.checkbox,
                            text: prev.text + "\n" + currentTrimmed
                        ))
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(items: items))
                continue
            }

            // 8. Regular paragraph line
            paragraphBuffer.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    private static func parseFenceOpening(_ trimmed: String) -> (marker: Character, count: Int, language: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") { return nil }
        let language = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        return (first, count, language)
    }

    private static func isFenceClosing(_ trimmed: String, marker: Character, minCount: Int) -> Bool {
        let count = trimmed.prefix { $0 == marker }.count
        guard count >= minCount else { return false }
        return trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let after = trimmed.dropFirst(hashes)
        guard after.first == " " || after.first == "\t" else { return nil }
        let title = after.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (min(hashes, 4), title)
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first,
              first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseListLine(_ rawLine: String) -> MarkdownListItem? {
        var leadingSpaces = 0
        for ch in rawLine {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 2 }
            else { break }
        }
        let indent = min(leadingSpaces / 2, 4)
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

        // Unordered: -, *, +
        for prefix in ["- ", "* ", "+ "] {
            if trimmed.hasPrefix(prefix) {
                let body = String(trimmed.dropFirst(2))
                if let task = parseCheckbox(body) {
                    return MarkdownListItem(indentLevel: indent, ordinal: nil, checkbox: task.checked, text: task.text)
                }
                return MarkdownListItem(indentLevel: indent, ordinal: nil, checkbox: nil, text: body)
            }
        }

        // Ordered: 1. or 1)
        let digits = trimmed.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 4, let number = Int(digits) {
            let afterDigits = trimmed.dropFirst(digits.count)
            if afterDigits.hasPrefix(". ") || afterDigits.hasPrefix(") ") {
                let body = String(afterDigits.dropFirst(2))
                return MarkdownListItem(indentLevel: indent, ordinal: number, checkbox: nil, text: body)
            }
        }
        return nil
    }

    private static func parseCheckbox(_ body: String) -> (checked: Bool, text: String)? {
        if body.hasPrefix("[ ] ") {
            return (false, String(body.dropFirst(4)))
        }
        if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
            return (true, String(body.dropFirst(4)))
        }
        return nil
    }

    private static func parseTableDelimiter(_ trimmed: String) -> [MarkdownTableAlignment]? {
        guard trimmed.contains("|") && trimmed.contains("-") else { return nil }
        let rawCells = splitRawPipeCells(trimmed)
        guard !rawCells.isEmpty else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        for cell in rawCells {
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return nil }
            let leftColon = c.hasPrefix(":")
            let rightColon = c.hasSuffix(":")
            var core = c
            if leftColon { core.removeFirst() }
            if rightColon && !core.isEmpty { core.removeLast() }
            guard core.count >= 3 && core.allSatisfy({ $0 == "-" }) else { return nil }
            if leftColon && rightColon {
                alignments.append(.center)
            } else if rightColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func splitRawPipeCells(_ trimmed: String) -> [String] {
        var working = trimmed
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") { working.removeLast() }
        return working.components(separatedBy: "|")
    }

    private static func splitTableRow(_ trimmed: String, expectedColumns: Int) -> [String] {
        var cells = splitRawPipeCells(trimmed).map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.count < expectedColumns {
            cells.append(contentsOf: Array(repeating: "", count: expectedColumns - cells.count))
        } else if cells.count > expectedColumns {
            cells = Array(cells.prefix(expectedColumns))
        }
        return cells
    }
}

enum MarkdownInlineFormatter {
    private static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    static func attributed(_ raw: String) -> AttributedString {
        guard var parsed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(raw)
        }

        for run in parsed.runs {
            let range = run.range
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                parsed[range].font = DS.Typography.code
                parsed[range].backgroundColor = DS.Color.surfaceSunken
            }
            if let link = run.link {
                let scheme = link.scheme?.lowercased() ?? ""
                if allowedSchemes.contains(scheme) {
                    parsed[range].foregroundColor = DS.Color.accent
                } else {
                    // Strip unsafe or local schemes per output-and-ui.md security rules.
                    parsed[range].link = nil
                }
            }
        }
        return parsed
    }
}
