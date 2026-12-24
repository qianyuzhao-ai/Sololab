import Foundation
import SololabCore

/// Keeps ACP identifiers intact. Only the visible name is shortened.
struct ModelEntry: Identifiable {
    let option: ModelOption
    var id: String { option.id }
    let provider: String
    let title: String
    let family: String
    let variant: Bool
    let keywords: String

    init(_ option: ModelOption) {
        self.option = option
        var name = option.name.isEmpty ? option.id : option.name
        let namespace = [option.id, name].compactMap { value -> String? in
            guard let slash = value.firstIndex(of: "/"), slash != value.startIndex,
                  !value[..<slash].contains(where: \.isWhitespace) else { return nil }
            return String(value[..<slash])
        }.first
        var source = namespace ?? ""
        if let tail = name.range(of: #" \([a-zA-Z][a-zA-Z0-9._-]*\)$"#, options: .regularExpression) {
            let suffix = String(name[tail].dropFirst(2).dropLast())
            if source.caseInsensitiveCompare(suffix) == .orderedSame ||
                (source.isEmpty && option.id == String(name[..<tail.lowerBound])) {
                source = suffix
                name = String(name[..<tail.lowerBound])
            }
        }
        provider = source.lowercased()
        if !source.isEmpty, name.lowercased().hasPrefix(provider + "/") {
            name = String(name.dropFirst(source.count + 1))
        }
        title = name
        keywords = [option.id, option.name, provider].joined(separator: " ").lowercased()
        let base = name.replacingOccurrences(
            of: #"(?i)(?:[ -]+(?:\(?20\d\d-?\d\d-?\d\d\)?|healthcare|daybreak(?:\s+.*)?|preview))+$"#,
            with: "", options: .regularExpression
        )
        family = base.lowercased()
        variant = base != name
    }
}

struct ModelDirectory {
    enum Filter: Hashable { case all, favorites, provider(String) }
    enum Group: Hashable { case favorites, recent, provider(String) }
    struct Section: Identifiable {
        let id: Group
        let title: String
        let entries: [ModelEntry]
        var variants: [ModelEntry] = []
    }

    let entries: [ModelEntry]
    let providers: [String]
    private let byID: [String: ModelEntry]

    init(_ models: [ModelOption]) {
        var seen = Set<String>()
        entries = models.filter { seen.insert($0.id).inserted }.map(ModelEntry.init)
        providers = Set(entries.map(\.provider)).sorted()
        byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    func sections(
        query: String, filter: Filter, favorites: [String], recent: [String],
        selected: String? = nil
    ) -> [Section] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        var shown = Set<String>()
        var result: [Section] = []
        func matches(_ entry: ModelEntry) -> Bool {
            if case let .provider(provider) = filter, provider != entry.provider { return false }
            return words.allSatisfy { entry.keywords.contains($0) }
        }
        func pin(_ ids: [String], _ group: Group, title: String) {
            let pins = ids.compactMap { byID[$0] }.filter { matches($0) && shown.insert($0.id).inserted }
            if !pins.isEmpty { result.append(Section(id: group, title: title, entries: pins)) }
        }
        if filter == .favorites || (words.isEmpty && filter == .all) {
            pin(favorites, .favorites, title: "收藏")
            if filter == .favorites { return result }
            pin(Array(recent.prefix(5)), .recent, title: "最近使用")
        }
        let groups = Dictionary(grouping: entries.filter(matches), by: \.provider)
        for provider in providers {
            guard let group = groups[provider] else { continue }
            var families = Set(group.filter { !$0.variant || $0.id == selected || shown.contains($0.id) }.map(\.family))
            var primary: [ModelEntry] = []
            var variants: [ModelEntry] = []
            for entry in group where !shown.contains(entry.id) {
                if words.isEmpty && entry.variant && entry.id != selected && !families.insert(entry.family).inserted {
                    variants.append(entry)
                } else {
                    primary.append(entry)
                }
            }
            if !primary.isEmpty || !variants.isEmpty {
                result.append(Section(id: .provider(provider), title: provider.isEmpty ? "模型" : provider,
                                      entries: primary, variants: variants))
            }
        }
        return result
    }

    static func move(_ id: String?, by delta: Int, in ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let id, let index = ids.firstIndex(of: id) else { return delta < 0 ? ids.last : ids.first }
        return ids[(index + delta + ids.count) % ids.count]
    }
}

extension ModelEffort {
    func choice(_ preferred: String?) -> ConfigOptionChoice? {
        levels.first { $0.value == preferred } ?? levels.first { $0.value == current }
    }
}

struct ModelSelection {
    let model: ModelOption
    let thought: ConfigOptionChoice?
    let speed: ConfigOptionChoice?

    init(model: ModelOption, thought: String?, speed: String?) {
        self.model = model
        self.thought = model.effort?.choice(thought)
        self.speed = model.speed?.choice(speed)
    }

    @MainActor func apply(to chat: Conversation) {
        chat.modelId = model.id
        chat.model = model.name
        chat.thoughtLevel = thought?.value
        chat.thoughtLevelName = thought?.name
        chat.speed = speed?.value
        chat.speedName = speed?.name
        chat.modelFallbackPrompt = nil
        chat.bumpRevision()
    }
}
