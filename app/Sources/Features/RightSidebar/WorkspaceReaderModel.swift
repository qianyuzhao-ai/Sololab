import Foundation

struct WorkspaceSplitRow: Equatable, Sendable {
    typealias Line = UnifiedDiffBuilder.DiffLine
    let before: Line?
    let after: Line?

    /// Each edit run occupies max(deletions, additions) rows. Never zip across context
    /// lines, hunk boundaries or unrelated snapshot fragments.
    static func align(_ lines: [Line]) -> [Self] {
        var rows: [Self] = []
        rows.reserveCapacity(lines.count)
        var cursor = 0
        while cursor < lines.count {
            let line = lines[cursor]
            if line.kind == .context {
                let onlyNew = line.oldLineNumber == nil && line.newLineNumber != nil
                rows.append(Self(before: onlyNew ? nil : line, after: line))
                cursor += 1
                continue
            }
            // Use ranges into the original buffer instead of copying a full added file.
            let removed = cursor
            while cursor < lines.count && lines[cursor].kind == .removed { cursor += 1 }
            let added = cursor
            while cursor < lines.count && lines[cursor].kind == .added { cursor += 1 }
            for i in 0..<max(added - removed, cursor - added) {
                rows.append(Self(before: removed + i < added ? lines[removed + i] : nil,
                                 after: added + i < cursor ? lines[added + i] : nil))
            }
        }
        return rows
    }
}

struct WorkspaceLineSelection: Equatable, Sendable {
    let section: Int
    let lines: ClosedRange<Int>

    var suffix: String {
        lines.lowerBound == lines.upperBound ? "\(lines.lowerBound)" : "\(lines.lowerBound)-\(lines.upperBound)"
    }

    func contains(_ number: Int?, section: Int) -> Bool {
        self.section == section && number.map(lines.contains) == true
    }

    /// A gutter drag may cross deletions or blank split cells. Only real new-side line
    /// numbers may be endpoints of a reference, independent of the drag direction.
    static func dragging(section: Int, start: Int, end: Int, count: Int,
                         newNumber: (Int) -> Int?) -> Self? {
        guard start >= 0, start < count, let first = newNumber(start) else { return nil }
        var lastIndex = min(count - 1, max(0, end))
        while lastIndex != start, newNumber(lastIndex) == nil {
            lastIndex += lastIndex < start ? 1 : -1
        }
        let last = newNumber(lastIndex) ?? first
        return Self(section: section, lines: min(first, last)...max(first, last))
    }
}

enum WorkspaceSyntax {
    enum Role: Equatable { case keyword, string, comment, number }
    struct Token: Equatable {
        let range: NSRange
        let role: Role
    }

    private static let keywords: Set<String> = [
        "actor", "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
        "defer", "def", "default", "do", "else", "enum", "export", "extends", "extension", "false",
        "final", "finally", "fn", "for", "from", "func", "function", "guard", "if", "impl", "import",
        "in", "init", "interface", "internal", "is", "let", "match", "mod", "mut", "new", "nil",
        "null", "open", "override", "package", "private", "protected", "protocol", "pub", "public",
        "return", "self", "some", "static", "struct", "super", "switch", "this", "throw", "throws",
        "trait", "true", "try", "type", "typealias", "use", "var", "void", "where", "while", "yield"
    ]
    private static let pattern = try? NSRegularExpression(
        pattern: #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|//.*|/\*.*?(?:\*/|$)|#.*|\b[0-9]+(?:\.[0-9]+)?\b|\b[A-Za-z_][A-Za-z_0-9]*\b"#
    )

    static func tokens(_ line: String) -> [Token] {
        guard line.utf8.count <= 16_384, let pattern else { return [] }
        let full = NSRange(line.startIndex..., in: line)
        let text = line as NSString
        return pattern.matches(in: line, range: full).compactMap { match in
            let value = text.substring(with: match.range)
            let role: Role
            switch value.first {
            case "\"", "'": role = .string
            case "/", "#": role = .comment
            case let ch? where ch.isNumber: role = .number
            default:
                guard keywords.contains(value) else { return nil }
                role = .keyword
            }
            return Token(range: match.range, role: role)
        }
    }
}

struct WorkspaceFindHit: Equatable, Sendable {
    let index: Int
    let range: NSRange

    static func find(_ needle: String, in lines: [String]) async throws -> [Self] {
        guard !needle.isEmpty else { return [] }
        var hits: [Self] = []
        for (index, line) in lines.enumerated() {
            try Task.checkCancellation()
            let text = line as NSString
            var start = 0
            while start < text.length {
                try Task.checkCancellation()
                let match = text.range(of: needle, options: [.caseInsensitive],
                                       range: NSRange(location: start, length: text.length - start))
                guard match.location != NSNotFound, match.length > 0 else { break }
                hits.append(Self(index: index, range: match))
                start = NSMaxRange(match)
            }
        }
        return hits
    }
}
