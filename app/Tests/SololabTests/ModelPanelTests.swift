import AppKit
import Foundation
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct ModelPanelTests {
    private let models = [
        ModelOption(id: "openai/gpt", name: "openai/GPT"),
        ModelOption(id: "openai/gpt-20240806", name: "GPT (2024-08-06)"),
        ModelOption(id: "openai/gpt-health", name: "GPT Healthcare"),
        ModelOption(id: "openai/gpt-preview", name: "GPT Preview"),
        ModelOption(id: "openai/gpt-daybreak", name: "GPT Daybreak Experimental"),
        ModelOption(id: "deepseek/v4", name: "DeepSeek V4"),
        ModelOption(id: "openrouter/anthropic/test", name: "openrouter/Claude"),
        ModelOption(id: "openrouter/anthropic/test-20250514", name: "Claude-20250514")
    ]

    @Test func directoryGroupsAndExpandsWithoutLosingExactIDs() {
        let directory = ModelDirectory(models)
        #expect(directory.providers == ["deepseek", "openai", "openrouter"])
        #expect(directory.entries[6].title == "Claude")
        #expect(directory.entries[6].id == "openrouter/anthropic/test")
        let suffix = ModelEntry(ModelOption(id: "abc", name: "abc (provider)"))
        #expect(suffix.provider == "provider" && suffix.title == "abc")
        let groups = directory.sections(query: "", filter: .all, favorites: [], recent: [])
        #expect(groups.map { $0.variants.count } == [0, 4, 1])
        #expect(groups.flatMap(\.entries).map(\.title) == ["DeepSeek V4", "GPT", "Claude"])
        let found = directory.sections(query: " GPT  OpenAI 08-06 ", filter: .all, favorites: [], recent: [])
        #expect(found.flatMap(\.entries).map(\.id) == ["openai/gpt-20240806"])
        let visible = directory.sections(query: "gpt", filter: .provider("openai"), favorites: [], recent: [])
        #expect(visible.flatMap(\.entries).count == 5 && visible.flatMap(\.variants).isEmpty)
        let filtered = directory.sections(query: "gpt", filter: .provider("deepseek"), favorites: [], recent: [])
        #expect(filtered.isEmpty)
        let pinned = directory.sections(query: "", filter: .all, favorites: ["openai/gpt"],
                                        recent: ["openai/gpt", "openai/gpt-health", "gone"])
        #expect(pinned.first?.id == .favorites && pinned[1].id == .recent)
        #expect(pinned[1].entries.map(\.id) == ["openai/gpt-health"])
        let all = pinned.flatMap { ($0.entries + $0.variants).map(\.id) }
        #expect(all.count == Set(all).count && all.count == models.count)
        #expect(ModelDirectory.move(all.last, by: 1, in: all) == all.first)
        #expect(ModelDirectory.move(all.first, by: -1, in: all) == all.last)
        #expect(ModelDirectory.move(nil, by: 1, in: []) == nil)
    }

    @Test func largeDirectoryKeepsSelectedVariantVisibleAndSearchesAcrossProviders() {
        var catalog: [ModelOption] = []
        for provider in 0..<4 {
            for family in 0..<30 {
                for suffix in ["", "-20250415", " Preview"] {
                    let name = "family-\(family)\(suffix)"
                    catalog.append(ModelOption(id: "vendor\(provider)/\(name)", name: name))
                }
            }
        }
        let directory = ModelDirectory(catalog + catalog.prefix(3))
        #expect(directory.entries.count == 360)
        let current = "vendor2/family-27-20250415"
        let groups = directory.sections(query: "", filter: .all, favorites: [], recent: [], selected: current)
        #expect(groups.map { $0.entries.count } == [30, 30, 31, 30])
        #expect(groups.flatMap(\.variants).count == 239)
        #expect(groups[2].entries.contains { $0.id == current })
        let result = directory.sections(query: "VeNdOr2 family-27 20250415", filter: .all,
                                        favorites: [], recent: [])
        #expect(result.flatMap(\.entries).map(\.id) == [current])
        let narrowed = directory.sections(query: "family-27 preview", filter: .provider("vendor3"),
                                          favorites: [], recent: [])
        let visible = narrowed.flatMap(\.entries).map(\.id)
        #expect(ModelDirectory.move(current, by: 1, in: visible) == "vendor3/family-27 Preview")
    }

    @Test func preferencesArePersistentScopedAndPruned() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for model in models {
            settings.updateRecentModels(for: .pi, available: models, selecting: model.id)
        }
        settings.updateRecentModels(for: .pi, available: models, selecting: models[5].id)
        settings.toggleFavorite(models[2].id, for: .pi)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.favoriteModelIds[.pi] == [models[2].id])
        #expect(restored.favoriteModelIds[.agy] == [])
        #expect(restored.recentModelIds[.pi] == [5, 7, 6, 4, 3].map { models[$0].id })
        #expect(restored.recentModelIds[.codex] == [])
        restored.updateRecentModels(for: .pi, available: [models[3]])
        #expect(restored.recentModelIds[.pi] == [models[3].id])
    }

    @Test func largeCatalogLazyProbeCachesAndRollsBackFailedConfiguration() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        try workspace.write("many")
        let engine = workspace.engine
        await engine.start(autoSync: false)
        let catalog = try #require(workspace.store.agentCatalogs[.pi])
        #expect(catalog.models.count == 60 && catalog.currentModeId == nil)
        #expect(catalog.usesModelPanel(for: .codex))
        #expect(!workspace.trace.contains("set_config_option"))
        let chat = workspace.chat
        chat.applyCatalogDefaults(catalog, preferredModelId: "beta/1", preferredThoughtLevel: "low", onlyIfUnset: false)
        #expect(chat.thoughtLevel == "low")
        let resolved = try await engine.resolveModel("beta/1", for: .pi)
        _ = try await engine.resolveModel("beta/1", for: .pi)
        #expect(workspace.trace.components(separatedBy: "set_config_option").count == 2)
        ModelSelection(model: resolved, thought: "high", speed: nil).apply(to: chat)
        #expect(chat.modelId == "beta/1" && chat.thoughtLevel == "low" && chat.thoughtLevelName == "low")
        await #expect(throws: HistoryError.self) { try await engine.resolveModel("gamma/2", for: .pi) }
        #expect(chat.modelId == "beta/1")
        try workspace.write("restricted")
        chat.draft = "must stay in editor"
        engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(chat.modelId == "alpha/0" && chat.thoughtLevel == "high")
        #expect(chat.draft == "must stay in editor" && !workspace.trace.contains(chat.draft))
        #expect(chat.blocks.contains { if case .note = $0 { true } else { false } })
    }

    @Test func panelFitsDesignTokensForBothTargets() throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        var catalog = SessionCatalog(modelConfigId: "model", currentModelId: models[0].id, models: models,
                                     thoughtConfigId: nil, currentThoughtLevel: nil, thoughtLevels: [])
        catalog.models[0].effort = ModelEffort(current: "high", levels: [.init(value: "high", name: "high")])
        for target in [ModelPanel.Target.defaults(workspace.store), .conversation(workspace.chat)] {
            let view = NSHostingView(rootView: ModelPanel(agent: .pi, catalog: catalog, engine: workspace.engine,
                                                         settings: settings, target: target))
            #expect(view.fittingSize == NSSize(width: DS.Size.modelPopoverWidth, height: DS.Size.modelPopoverHeight))
        }
    }
}
