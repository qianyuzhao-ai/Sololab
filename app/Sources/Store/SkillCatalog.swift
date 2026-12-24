import Foundation
import SololabCore

enum SlashKeyAction: Sendable {
    case moveUp
    case moveDown
    case confirm
    case dismiss
}

enum SlashItemKind: String, Sendable, Equatable {
    case command
    case skill
}

struct SlashPickerItem: Identifiable, Equatable, Sendable {
    let id: String
    let item: SlashCommandItem
    let kind: SlashItemKind
    let displayDescription: String
    let inputHint: String
    let nameLowercased: String
    let descriptionLowercased: String

    var name: String { item.name }
    var description: String { displayDescription }

    init(
        item: SlashCommandItem,
        kind: SlashItemKind,
        displayDescription: String? = nil,
        inputHint: String? = nil
    ) {
        self.item = item
        self.kind = kind
        let resolvedDesc = displayDescription ?? item.description
        let resolvedHint = inputHint ?? item.inputHint
        self.displayDescription = resolvedDesc
        self.inputHint = resolvedHint
        self.nameLowercased = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.descriptionLowercased = "\(item.description) \(resolvedDesc) \(resolvedHint)".lowercased()
        self.id = "\(kind.rawValue):\(self.nameLowercased)"
    }
}

struct SlashPickerSections: Equatable, Sendable {
    let commands: [SlashPickerItem]
    let skills: [SlashPickerItem]
    let allItems: [SlashPickerItem]

    var isEmpty: Bool { allItems.isEmpty }
    var totalCount: Int { allItems.count }

    static let empty = SlashPickerSections(commands: [], skills: [])

    init(commands: [SlashPickerItem], skills: [SlashPickerItem]) {
        self.commands = commands
        self.skills = skills
        var combined: [SlashPickerItem] = []
        combined.reserveCapacity(commands.count + skills.count)
        combined.append(contentsOf: commands)
        combined.append(contentsOf: skills)
        self.allItems = combined
    }
}

enum SkillCatalog {
    @MainActor private static var directoryCache: [String: [SlashCommandItem]] = [:]
    @MainActor private static var loadingRoots: Set<String> = []
    @MainActor private(set) static var localSkillsRevision: Int = 0

    private static let codexEphemeralCommands: Set<String> = [
        "status", "mcp", "skills", "compact", "rename", "logout"
    ]
    private static let agyEphemeralCommands: Set<String> = [
        "usage", "compact", "status", "help", "skills", "mcp", "model", "rename", "clear", "logout"
    ]
    private static let grokEphemeralCommands: Set<String> = [
        "context", "session-info", "always-approve", "memory", "flush", "compact", "feedback"
    ]
    private static let piEphemeralCommands: Set<String> = [
        "session", "compact", "autocompact", "export", "name",
        "steering", "follow-up", "changelog", "queue"
    ]

    static func piGuidance(_ draft: String, commands: [SlashCommandItem]) -> String? {
        guard let command = leadingSlashCommandName(in: draft),
              !commands.contains(where: { $0.name.lowercased() == command }) else { return nil }
        switch command {
        case "model", "thinking":
            return "请使用输入框下方的模型选择器调整模型和思考强度。"
        case "clear":
            return "要开始空白对话，请在侧边栏选择「新建会话」。原会话会保留。"
        case "queue":
            return "当前 Pi 入口未提供 /queue。回复进行中可使用输入框下方的「排队」。"
        default:
            return nil
        }
    }

    private static func piDescription(_ item: SlashCommandItem, kind: SlashItemKind) -> String {
        let source: String
        if kind == .skill {
            source = "Pi 当前项目已加载"
        } else if piEphemeralCommands.contains(item.name) {
            source = "内置"
        } else if item.source == "prompt" || item.description == "(prompt)" {
            source = "提示词模板"
        } else if item.source == "extension" || item.description == "(extension)" {
            source = "扩展命令"
        } else {
            // The adapter can omit the source. Never infer trust from a local file.
            source = "Pi 命令"
        }
        return item.description.isEmpty || ["(prompt)", "(extension)", "(skill)"].contains(item.description)
            ? source : "\(source) · \(item.description)"
    }

    /// Built-in slash commands for providers whose ACP `availableCommands` mixes
    /// commands and skills without an explicit prefix or metadata marker.
    private static let agyBuiltinCommands: Set<String> = [
        "goal", "compact", "schedule", "browser", "plan", "grill-me",
        "teamwork", "learn", "boost", "swarm", "usage", "artifact",
        "help", "clear", "status", "skills", "mcp", "model", "rename", "logout"
    ]

    private static let agyCommandGuides: [String: (summary: String, hint: String)] = [
        "plan": ("先制定分步实施计划，确认后再修改代码", "<功能或重构目标>"),
        "grill-me": ("逐题追问澄清需求细节与设计边界", "<需求或设计想法>"),
        "goal": ("长程自主推进并严格验证，直至完整达成目标", "<长程任务目标>"),
        "boost": ("启用多视角深度推理、战略规划与严格验证", "<复杂研发或调研课题>"),
        "teamwork": ("调度多个自主子 Agent 协同分工完成项目", "<大型多模块任务>"),
        "learn": ("提炼当前会话中的纠正或配置经验为持久规则", "[需沉淀的规则或经验]"),
        "browser": ("网页交互与调试（可点左下角地球图标开启会话级 Chrome）", "<网页或调试目标>"),
        "compact": ("压缩并摘要当前上下文以释放窗口空间", "[保留重点]"),
        "schedule": ("设置一次性计时器或周期性执行指令", "<定时或周期指令>"),
        "usage": ("查询当前账号 5 小时与每周模型池剩余配额", "")
    ]
    private static let codexCommandGuides: [String: (summary: String, hint: String)] = [
        "status": ("查看当前会话模型配置、连接状态与 Token 用量", ""),
        "mcp": ("查看 MCP 服务连接状态，或执行 reconnect 重连", "[reconnect]"),
        "skills": ("列出当前工作区已加载的可用 Skills", ""),
        "compact": ("压缩并摘要当前对话上下文以释放窗口空间", "[可选压缩重点]"),
        "review": ("审查当前未提交代码改动，可附带自定义审查要求", "[可选审查要求]"),
        "review-branch": ("对比指定基准分支执行代码审查", "<目标分支名>"),
        "review-commit": ("针对指定 Git 提交执行代码审查", "<commit SHA>"),
        "goal": ("设定、暂停、恢复或清除持续推进的会话目标", "[<目标描述>|clear|pause|resume]"),
        "plan": ("切换审慎规划模式，或附带目标直接制定实施计划", "[可选规划目标]"),
        "rename": ("重命名当前 Codex 会话标题", "<新会话标题>"),
        "logout": ("退出当前 Codex 登录账号", "")
    ]
    private static let grokBuiltinCommands: Set<String> = [
        "compact", "always-approve", "memory", "flush", "dream",
        "context", "session-info", "feedback", "deep-research", "workflow",
        "help", "clear", "status", "model", "plan"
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

    /// Extracts trailing argument text after `/command` (trimmed).
    private static func trailingSlashArguments(in text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return "" }
        let afterSlash = trimmed.dropFirst()
        let afterCommand = afterSlash.drop { !$0.isWhitespace && !$0.isNewline }
        return afterCommand.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns true for built-in CLI inspection/control slash commands that CLIs execute
    /// transiently without persisting a turn in session history replay.
    static func isEphemeralSlashCommand(_ text: String, for agent: Agent) -> Bool {
        guard let command = leadingSlashCommandName(in: text) else { return false }
        switch agent {
        case .codex:
            if command.hasPrefix("$") { return false }
            if codexEphemeralCommands.contains(command) { return true }
            let args = trailingSlashArguments(in: text)
            switch command {
            case "plan":
                // Bare `/plan` toggles collaborationMode locally in codex-acp without starting a turn;
                // `/plan <objective>` enters the transcript (with outputRequiresTranscript / reconcile_history safety).
                return args.isEmpty
            case "goal":
                let lower = args.lowercased()
                return lower.isEmpty || lower == "pause" || lower == "clear"
            case "review-branch", "review-commit":
                // Missing required target prints local usage help without starting a Codex turn.
                return args.isEmpty
            default:
                return false
            }
        case .agy:
            return agyEphemeralCommands.contains(command)
        case .grok:
            return grokEphemeralCommands.contains(command)
        case .pi:
            return piEphemeralCommands.contains(command)
        }
    }

    /// Preloads local `SKILL.md` directories off the main actor so typing `/` never blocks UI rendering.
    @MainActor @discardableResult
    static func preloadLocalSkills(projectPath: String?) async -> Int {
        let roots = localSkillRoots(projectPath: projectPath)
        let uncached = roots.filter { directoryCache[$0] == nil && !loadingRoots.contains($0) }
        guard !uncached.isEmpty else { return localSkillsRevision }
        for root in uncached {
            loadingRoots.insert(root)
        }
        let scanned = await Task.detached(priority: .utility) {
            var batch: [(String, [SlashCommandItem])] = []
            batch.reserveCapacity(uncached.count)
            for root in uncached {
                batch.append((root, Self.scanSkillDirectory(atPath: root)))
            }
            return batch
        }.value
        var addedAny = false
        for (root, items) in scanned {
            loadingRoots.remove(root)
            directoryCache[root] = items
            if !items.isEmpty { addedAny = true }
        }
        if addedAny {
            localSkillsRevision &+= 1
        }
        return localSkillsRevision
    }

    /// Merges ACP commands and cached local skills into separated Commands and Skills sections.
    /// Reads only from already-cached local directories to avoid main-thread disk I/O during typing.
    @MainActor static func groupedSections(
        agent: Agent,
        chatCommands: [SlashCommandItem],
        catalogCommands: [SlashCommandItem],
        projectPath: String?
    ) -> SlashPickerSections {
        let localSkills = agent == .pi ? [] : cachedLocalSkillFiles(projectPath: projectPath)
        return groupedSections(
            agent: agent,
            chatCommands: chatCommands,
            catalogCommands: catalogCommands,
            localSkills: localSkills
        )
    }

    /// Pure grouping helper separating built-in CLI commands from skills with canonical deduplication.
    static func groupedSections(
        agent: Agent,
        chatCommands: [SlashCommandItem],
        catalogCommands: [SlashCommandItem],
        localSkills: [SlashCommandItem]
    ) -> SlashPickerSections {
        var seenExact = Set<String>()
        var seenCanonicalSkills = Set<String>()
        var commands: [SlashPickerItem] = []
        var skills: [SlashPickerItem] = []

        func appendACP(_ list: [SlashCommandItem]) {
            for item in list {
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !key.isEmpty, seenExact.insert(key).inserted else { continue }
                let kind = classifyACPItem(item, lowercasedName: key, for: agent)
                let guide: (summary: String, hint: String)? = {
                    guard kind == .command else { return nil }
                    switch agent {
                    case .agy: return agyCommandGuides[key]
                    case .codex: return codexCommandGuides[key]
                    case .grok, .pi: return nil
                    }
                }()
                let resolvedDescription = agent == .pi
                    ? piDescription(item, kind: kind) : guide?.summary ?? item.description
                let resolvedHint = !item.inputHint.isEmpty ? item.inputHint : (guide?.hint ?? "")
                let entry = SlashPickerItem(
                    item: SlashCommandItem(
                        name: item.name,
                        description: item.description,
                        inputHint: resolvedHint, source: item.source
                    ),
                    kind: kind,
                    displayDescription: resolvedDescription,
                    inputHint: resolvedHint
                )
                switch kind {
                case .command:
                    commands.append(entry)
                case .skill:
                    seenCanonicalSkills.insert(canonicalSkillKey(key))
                    skills.append(entry)
                }
            }
        }

        appendACP(chatCommands)
        if agent == .pi {
            return SlashPickerSections(commands: commands, skills: skills)
        }
        appendACP(catalogCommands)

        for item in localSkills {
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let canonical = canonicalSkillKey(key)
            guard !key.isEmpty,
                  !seenExact.contains(key),
                  seenCanonicalSkills.insert(canonical).inserted else { continue }
            seenExact.insert(key)
            skills.append(SlashPickerItem(item: item, kind: .skill))
        }

        return SlashPickerSections(commands: commands, skills: skills)
    }

    /// Resolves contextual argument hint and `/browser` guidance for the leading slash command in `draft`.
    static func activeCommandContext(
        in draft: String,
        agent: Agent,
        chatCommands: [SlashCommandItem],
        catalogCommands: [SlashCommandItem]
    ) -> (command: String, argumentHint: String?, showBrowserMCPHint: Bool)? {
        guard let command = leadingSlashCommandName(in: draft) else { return nil }
        let trimmedStart = draft.drop { $0.isWhitespace }
        let afterSlash = trimmedStart.dropFirst() // drop "/"
        let afterName = afterSlash.drop { !$0.isWhitespace && !$0.isNewline }
        let hasTrailingSpace = afterName.first?.isWhitespace == true
        let hasTypedArguments = !afterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let acpMatch = chatCommands.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == command
        } ?? (agent == .pi ? [] : catalogCommands).first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == command
        }
        let fallbackHint: String = {
            switch agent {
            case .agy: return agyCommandGuides[command]?.hint ?? ""
            case .codex: return codexCommandGuides[command]?.hint ?? ""
            case .grok, .pi: return ""
            }
        }()
        let rawHint = !(acpMatch?.inputHint.isEmpty ?? true) ? (acpMatch?.inputHint ?? "") : fallbackHint
        let argumentHint = (hasTrailingSpace && !hasTypedArguments && !rawHint.isEmpty) ? rawHint : nil
        let showBrowserHint = (agent == .agy && command == "browser")
        if argumentHint == nil && !showBrowserHint {
            return nil
        }
        return (command, argumentHint, showBrowserHint)
    }

    /// Builds the exact composer text inserted when selecting an item from `SlashSkillPickerPanel`.
    /// Codex skills use the `/$<skill>` trigger syntax so both ACP-advertised `$skill` items and
    /// locally discovered `.agents/skills` items activate Codex skills reliably.
    static func insertionDraft(for entry: SlashPickerItem, agent: Agent) -> String {
        let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if agent == .codex && entry.kind == .skill {
            let bare = trimmed.hasPrefix("$") ? String(trimmed.dropFirst()) : trimmed
            return "/$\(bare) "
        }
        return "/\(trimmed) "
    }

    static func filter(
        sections: SlashPickerSections,
        query: String
    ) -> SlashPickerSections {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return sections }
        return SlashPickerSections(
            commands: filterItems(sections.commands, lowercasedQuery: trimmed),
            skills: filterItems(sections.skills, lowercasedQuery: trimmed)
        )
    }

    static func filter(
        skills: [SlashCommandItem],
        query: String
    ) -> [SlashCommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return skills }
        let wrapped = skills.map { SlashPickerItem(item: $0, kind: .skill) }
        return filterItems(wrapped, lowercasedQuery: trimmed).map(\.item)
    }

    private static func filterItems(
        _ items: [SlashPickerItem],
        lowercasedQuery: String
    ) -> [SlashPickerItem] {
        var prefixMatches: [SlashPickerItem] = []
        var nameMatches: [SlashPickerItem] = []
        var descMatches: [SlashPickerItem] = []
        for entry in items {
            let searchableName = canonicalSkillKey(entry.nameLowercased)
            if entry.nameLowercased.hasPrefix(lowercasedQuery)
                || searchableName.hasPrefix(lowercasedQuery) {
                prefixMatches.append(entry)
            } else if entry.nameLowercased.contains(lowercasedQuery) {
                nameMatches.append(entry)
            } else if entry.descriptionLowercased.contains(lowercasedQuery) {
                descMatches.append(entry)
            }
        }
        var result: [SlashPickerItem] = []
        result.reserveCapacity(prefixMatches.count + nameMatches.count + descMatches.count)
        result.append(contentsOf: prefixMatches)
        result.append(contentsOf: nameMatches)
        result.append(contentsOf: descMatches)
        return result
    }

    private static func classifyACPItem(
        _ item: SlashCommandItem,
        lowercasedName: String,
        for agent: Agent
    ) -> SlashItemKind {
        if lowercasedName.hasPrefix("$") || lowercasedName.hasPrefix("skill:") {
            return .skill
        }
        switch agent {
        case .codex, .pi:
            return .command
        case .agy:
            return agyBuiltinCommands.contains(lowercasedName) ? .command : .skill
        case .grok:
            if grokBuiltinCommands.contains(lowercasedName)
                || item.description.hasPrefix("Workflow:") {
                return .command
            }
            return .skill
        }
    }

    private static func canonicalSkillKey(_ lowercasedName: String) -> String {
        var key = lowercasedName
        if key.hasPrefix("$") {
            key.removeFirst()
        } else if key.hasPrefix("skill:") {
            key.removeFirst("skill:".count)
        }
        return key.replacingOccurrences(of: "::", with: "-")
    }

    private static func localSkillRoots(projectPath: String?) -> [String] {
        var roots: [String] = []
        if let projectPath, !projectPath.isEmpty {
            let expanded = (projectPath as NSString).expandingTildeInPath
            roots.append((expanded as NSString).appendingPathComponent(".agents/skills"))
            roots.append((expanded as NSString).appendingPathComponent(".claude/skills"))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        roots.append((home as NSString).appendingPathComponent(".agents/skills"))
        return roots
    }

    @MainActor private static func cachedLocalSkillFiles(projectPath: String?) -> [SlashCommandItem] {
        var collected: [SlashCommandItem] = []
        for root in localSkillRoots(projectPath: projectPath) {
            if let cached = directoryCache[root] {
                collected.append(contentsOf: cached)
            }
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
            items.append(SlashCommandItem(
                name: meta.name,
                description: meta.description,
                inputHint: meta.inputHint
            ))
        }
        return items
    }

    static func parseSkillFrontMatter(_ text: String, fallbackName: String) -> (name: String, description: String, inputHint: String) {
        let lines = text.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (fallbackName, "", "")
        }
        var name = fallbackName
        var description = ""
        var inputHint = ""
        var readingBlockDescription = false
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }
            if readingBlockDescription {
                let isIndented = line.first == " " || line.first == "\t"
                if isIndented {
                    if !trimmed.isEmpty {
                        description = trimmed
                        readingBlockDescription = false
                    }
                    continue
                } else {
                    readingBlockDescription = false
                }
            }
            if trimmed.hasPrefix("name:") {
                let val = unquoteYAML(String(trimmed.dropFirst("name:".count)))
                if !val.isEmpty { name = val }
            } else if trimmed.hasPrefix("argument-hint:") {
                let val = unquoteYAML(String(trimmed.dropFirst("argument-hint:".count)))
                if !val.isEmpty { inputHint = val }
            } else if trimmed.hasPrefix("input-hint:") {
                let val = unquoteYAML(String(trimmed.dropFirst("input-hint:".count)))
                if !val.isEmpty { inputHint = val }
            } else if trimmed.hasPrefix("description:") {
                let rawVal = String(trimmed.dropFirst("description:".count)).trimmingCharacters(in: .whitespaces)
                if rawVal == ">" || rawVal == ">-" || rawVal == "|" || rawVal == "|-" {
                    readingBlockDescription = true
                } else {
                    let val = unquoteYAML(rawVal)
                    if !val.isEmpty { description = val }
                }
            }
        }
        return (name, description, inputHint)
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
