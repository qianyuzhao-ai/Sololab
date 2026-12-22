import Foundation
import SololabCore

struct ModelMenu {
    struct Choice {
        let model: ModelOption?
        let level: ConfigOptionChoice?
        let title: String
        let selected: Bool
        let isDefault: Bool

        @MainActor func apply(to chat: Conversation) {
            if let model {
                chat.modelId = model.id
                chat.model = model.name
            }
            chat.thoughtLevel = level?.value
            chat.thoughtLevelName = level?.name
        }
    }

    struct Group {
        let name: String
        var choices: [Choice]
        var selected: Choice? { choices.first(where: \.selected) }
        var preview: String? {
            selected?.title ?? choices.first(where: { $0.title.lowercased() == "medium" })?.title
                ?? choices.first(where: \.isDefault)?.title ?? choices.first?.title
        }
    }

    let main: [Group]
    let more: [Group]

    @MainActor init(chat: Conversation, catalog: SessionCatalog) {
        let activeID = chat.modelId ?? catalog.models.first(where: { $0.name == chat.model })?.id
            ?? catalog.currentModelId
        let activeLevel = chat.thoughtLevel ?? catalog.currentThoughtLevel
        var groups: [Group] = []
        if !catalog.thoughtLevels.isEmpty {
            // Some agents advertise effort independently, even without a model picker.
            let models: [ModelOption?] = catalog.models.isEmpty ? [nil] : catalog.models.map { $0 }
            groups = models.map { model in
                let active = model == nil || model?.id == activeID
                return Group(name: model?.name ?? chat.model, choices: catalog.thoughtLevels.map { level in
                    Choice(model: model, level: level, title: level.name,
                           selected: active && level.value == activeLevel,
                           isDefault: model?.id == catalog.currentModelId && level.value == catalog.currentThoughtLevel)
                })
            }
        } else {
            // Combined ACP variants must send their original model ID without a separate effort.
            for model in catalog.models {
                let (name, variant) = chat.agent == .agy ? Self.splitVariant(model.name) : (model.name, nil)
                let choice = Choice(model: model, level: nil, title: variant ?? model.name,
                                    selected: model.id == activeID, isDefault: model.id == catalog.currentModelId)
                if let index = groups.firstIndex(where: { $0.name == name }) {
                    groups[index].choices.append(choice)
                } else {
                    groups.append(Group(name: name, choices: [choice]))
                }
            }
        }
        let limit = chat.agent == .codex ? 4 : groups.count
        main = Array(groups.prefix(limit))
        more = Array(groups.dropFirst(limit))
    }

    private static func splitVariant(_ name: String) -> (String, String?) {
        let orchestrator = "Orchestrator "
        if name.hasPrefix(orchestrator) {
            let variant = name.dropFirst(orchestrator.count).trimmingCharacters(in: CharacterSet(charactersIn: "():-· "))
            if !variant.isEmpty { return ("Orchestrator", variant) }
        }
        guard let space = name.lastIndex(of: " ") else { return (name, nil) }
        let suffix = name[space...].trimmingCharacters(in: CharacterSet(charactersIn: " ()"))
        guard ["minimal", "low", "medium", "high", "xhigh", "max"].contains(suffix.lowercased())
        else { return (name, nil) }
        return (name[..<space].trimmingCharacters(in: CharacterSet(charactersIn: " ·-")), suffix)
    }
}
