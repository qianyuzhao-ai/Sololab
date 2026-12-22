import SololabCore
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var chat: Conversation
    let engine: any CoreEngineClient
    var catalog: SessionCatalog? = nil
    let selectAgent: (Agent) -> Void
    var sendShortcut: SendShortcut = .returnKey
    @State private var height: CGFloat = DS.Size.editorMinHeight
    @State private var isFocused = false
    @State private var isDropTargeted = false

    private var busy: Bool { chat.running || chat.waiting }
    private var disabled: Bool {
        chat.syncing || (!busy && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var submitTooltip: String {
        if busy { return "停止生成" }
        return sendShortcut == .commandReturn ? "发送  ⌘⏎" : "发送  ⏎"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if !chat.files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(chat.files, id: \.self) { file in
                            ContextPill(URL(fileURLWithPath: file).lastPathComponent, systemImage: "doc.text") {
                                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                                    chat.files.removeAll { $0 == file }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.xs)
                }
            }

            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text("向 \(chat.agent.rawValue) 提问…")
                        .font(DS.Typography.bodyReading)
                        .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .allowsHitTesting(false)
                }
                Editor(
                    text: $chat.draft,
                    height: $height,
                    sendShortcut: sendShortcut,
                    onFocusChange: { focused in
                        withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduceMotion)) {
                            isFocused = focused
                        }
                    }
                ) {
                    engine.send(chat)
                }
                .frame(height: height)
            }
            .padding(.horizontal, DS.Space.xs)

            HStack(spacing: DS.Space.xs) {
                IconButton("paperclip", label: "附加 UTF-8 文本文件（共 256 KB 以内）") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    for url in panel.urls where !chat.files.contains(url.path) {
                        chat.files.append(url.path)
                    }
                }
                .disabled(busy)

                Rectangle()
                    .fill(DS.Color.borderSubtle)
                    .frame(width: 0.5, height: DS.Size.iconLg)
                    .padding(.horizontal, DS.Space.xs)

                AgentPicker(chat: chat, selectAgent: selectAgent)
                    .disabled(busy)

                ModelEffortPicker(chat: chat, catalog: catalog)
                    .disabled(busy)

                AccessModePicker(chat: chat, catalog: catalog)
                    .disabled(busy)

                if !chat.availableCommands.isEmpty {
                    Menu {
                        ForEach(Array(chat.availableCommands.enumerated()), id: \.offset) { _, cmd in
                            Button {
                                let prefix = "/\(cmd.name) "
                                if chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    chat.draft = prefix
                                } else if !chat.draft.hasPrefix(prefix) {
                                    chat.draft = prefix + chat.draft
                                }
                            } label: {
                                if cmd.description.isEmpty {
                                    Text("/\(cmd.name)")
                                } else {
                                    Text("/\(cmd.name) — \(cmd.description)")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "slash.circle")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(busy)
                    .help("可用命令")
                }

                Spacer(minLength: DS.Space.md)

                if let pct = chat.contextUsagePercent, let ctx = chat.contextUsage {
                    Text("上下文 \(pct)%")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(pct >= 85 ? DS.Color.statusWarning : DS.Color.contentSecondary)
                        .padding(.trailing, DS.Space.xs)
                        .help("上下文占用 \(ctx.used) / \(ctx.size)")
                }

                ActionButton(
                    systemImage: busy ? "stop.fill" : "arrow.up",
                    accessibilityLabel: busy ? "停止" : "发送",
                    variant: busy ? .destructive : .primary,
                    size: .regular
                ) {
                    if busy { engine.stop(chat) } else { engine.send(chat) }
                }
                .disabled(disabled)
                .help(submitTooltip)
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.top, DS.Space.lg)
        .padding(.bottom, DS.Space.md)
        .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xxl, style: .continuous))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
                    .strokeBorder(DS.Color.accent, lineWidth: 1.5)
                    .allowsHitTesting(false)
            } else if isFocused {
                RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
                    .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard !busy else { return false }
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    let path = url.path
                    Task { @MainActor in
                        if !chat.files.contains(path) {
                            chat.files.append(path)
                        }
                    }
                }
            }
            return true
        }
    }
}
