import Foundation
import SololabCore

enum SlashKeyAction: Sendable {
    case moveUp
    case moveDown
    case confirm
    case dismiss
}

enum SkillCatalog {
    @MainActor private static var directoryCache: [String: [SlashCommandItem]] = [:]

    private static let codexEphemeralCommands: Set<String> = [
        "status", "mcp", "skills", "plan", "compact", "rename", "logout"
    ]
    private static let agyEphemeralCommands: Set<String> = [
        "usage", "compact"
    ]
    private static let grokEphemeralCommands: Set<String> = [
        "context", "session-info", "always-approve", "memory", "flush", "compact", "feedback"
    ]
    private static let piEphemeralCommands: Set<String> = [
        "session", "compact", "autocompact", "export", "name",
        "steering", "follow-up", "changelog", "mcp"
    ]

    /// Extracts the active `/query` token when the draft begins with `/` and has no whitespace yet.
    static func activeSlashQuery(in draft: String) -> String? {
        guard draft.hasPrefix("/") else { return nil }
        let rest = draft.dropFirst()
        guard !rest.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        return String(rest)
    }

    /// Extracts the leading `/command` token (without `/`, lowercased) from a submitted message.
    static func leadingSlashCommandName(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let rest = trimmed.dropFirst()
        guard let first = rest.first, !first.isWhitespace, !first.isNewline else {
            return nil
        }
        let token = rest.prefix { !$0.isWhitespace && !$0.isNewline }
        return token.isEmpty ? nil : String(token).lowercased()
    }

    /// Returns true for built-in CLI inspection/control slash commands that CLIs execute
    /// transiently without persisting a turn in session history replay.
    static func isEphemeralSlashCommand(_ text: String, for agent: Agent) -> Bool {
        guard let command = leadingSlashCommandName(in: text) else { return false }
        switch agent {
        case .codex:
            return codexEphemeralCommands.contains(command)
        case .agy:
            return agyEphemeralCommands.contains(command)
        case .grok:
            return grokEphemeralCommands.contains(command)
        case .pi:
            return piEphemeralCommands.contains(command)
        }
    }

    @MainActor static func mergedSkills(
        chatCommands: [SlashCommandItem],
        catalogCommands: [SlashCommandItem],
        projectPath: String?
    ) -> [SlashCommandItem] {
        var seen = Set<String>()
        var result: [SlashCommandItem] = []

        func appendUnique(_ list: [SlashCommandItem]) {
            for item in list {
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                result.append(item)
            }
        }

        appendUnique(chatCommands)
        appendUnique(catalogCommands)
        appendUnique(discoverLocalSkillFiles(projectPath: projectPath))
        return result
    }

    @MainActor static func filter(
        skills: [SlashCommandItem],
        query: String
    ) -> [SlashCommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return skills }
        let prefixMatches = skills.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
        }
        let descMatches = skills.filter {
            !$0.name.localizedCaseInsensitiveContains(trimmed)
                && $0.description.localizedCaseInsensitiveContains(trimmed)
        }
        return prefixMatches + descMatches
    }

    @MainActor private static func discoverLocalSkillFiles(projectPath: String?) -> [SlashCommandItem] {
        var roots: [String] = []
        if let projectPath, !projectPath.isEmpty {
            let expanded = (projectPath as NSString).expandingTildeInPath
            roots.append((expanded as NSString).appendingPathComponent(".agents/skills"))
            roots.append((expanded as NSString).appendingPathComponent(".claude/skills"))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        roots.append((home as NSString).appendingPathComponent(".agents/skills"))

        var collected: [SlashCommandItem] = []
        for root in roots {
            if let cached = directoryCache[root] {
                collected.append(contentsOf: cached)
                continue
            }
            let scanned = scanSkillDirectory(atPath: root)
            directoryCache[root] = scanned
            collected.append(contentsOf: scanned)
        }
        return collected
    }

    private static func scanSkillDirectory(atPath rootPath: String) -> [SlashCommandItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: rootPath) else {
            return []
        }
        var items: [SlashCommandItem] = []
        for folder in entries.sorted() where !folder.hasPrefix(".") {
            let skillFile = ((rootPath as NSString).appendingPathComponent(folder) as NSString)
                .appendingPathComponent("SKILL.md")
            guard fm.fileExists(atPath: skillFile),
                  let handle = FileHandle(forReadingAtPath: skillFile) else {
                continue
            }
            let headData = (try? handle.read(upToCount: 4096)) ?? Data()
            try? handle.close()
            let headText = String(decoding: headData, as: UTF8.self)
            let meta = parseSkillFrontMatter(headText, fallbackName: folder)
            items.append(SlashCommandItem(name: meta.name, description: meta.description))
        }
        return items
    }

    private static func parseSkillFrontMatter(_ text: String, fallbackName: String) -> (name: String, description: String) {
        let lines = text.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (fallbackName, "")
        }
        var name = fallbackName
        var description = ""
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }
            if trimmed.hasPrefix("name:") {
                let val = unquoteYAML(String(trimmed.dropFirst("name:".count)))
                if !val.isEmpty { name = val }
            } else if trimmed.hasPrefix("description:") {
                let val = unquoteYAML(String(trimmed.dropFirst("description:".count)))
                if !val.isEmpty { description = val }
            }
        }
        return (name, description)
    }

    private static func unquoteYAML(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            s.removeFirst()
            s.removeLast()
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
