import SwiftUI

struct ConversationView: View {
    let chat: Conversation
    let engine: any CoreEngineClient
    let selectAgent: (Agent) -> Void
    @State private var follow = true
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if chat.blocks.isEmpty {
                        ContentUnavailableView("新会话", systemImage: "text.bubble",
                            description: Text("在 \(chat.project) 中预览 \(chat.agent.rawValue) 的模拟回复"))
                            .padding(.top, 100)
                    }
                    ForEach(chat.blocks.indices, id: \.self) { i in
                        BlockView(block: chat.blocks[i]) { engine.answer($0, in: chat) }
                    }
                    Color.clear.frame(height: 22).id("bottom")
                }
                .frame(maxWidth: 704, alignment: .leading)
                .padding(.horizontal, 32).frame(maxWidth: .infinity)
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting { follow = false }
                if phase == .idle {
                    follow = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 24
                }
            }
            .onChange(of: chat.blocks.last) {
                if follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !follow {
                    Button("回到最新", systemImage: "arrow.down") {
                        follow = true; proxy.scrollTo("bottom", anchor: .bottom)
                    }.buttonStyle(.bordered).padding(6)
                }
            }
        }
        Composer(chat: chat, engine: engine, selectAgent: selectAgent)
            .frame(maxWidth: 704).padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 22)
    }
}

struct BlockView: View {
    let block: Block
    let answer: (String) -> Void
    @State private var expanded = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch block {
        case let .prompt(text, files):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(files, id: \.self) { file in
                    Label(file, systemImage: "doc.text").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text(text).textSelection(.enabled).lineSpacing(5)
            }.font(.system(size: 14)).padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.042), in: .rect(cornerRadius: 14))
                .padding(.vertical, 15)
        case let .activity(icon, title, duration, detail):
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 1)) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon).frame(width: 16)
                    Text(title)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer()
                    Text(duration).monospacedDigit().font(.caption)
                }.foregroundStyle(.secondary).frame(height: 27).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                Text(detail).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: .rect(cornerRadius: 8))
                    .padding(.leading, 24).padding(.vertical, 6)
            }
        case let .prose(text):
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                .font(.system(size: 14)).lineSpacing(6).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 17)
        case let .code(language, source):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(language).font(.system(size: 12, weight: .medium))
                    Spacer()
                    IconButton(copied ? "checkmark" : "doc.on.doc", "复制代码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                }.foregroundStyle(.secondary)
                Text(source).font(.system(size: 13, design: .monospaced)).lineSpacing(4).textSelection(.enabled)
            }.padding(.horizontal, 16).padding(.top, 7).padding(.bottom, 16)
                .background(.primary.opacity(0.041), in: .rect(cornerRadius: 12)).padding(.top, 15)
        case let .question(title, choices):
            VStack(alignment: .leading, spacing: 14) {
                Label(title, systemImage: "hand.raised").fontWeight(.medium)
                HStack {
                    ForEach(choices, id: \.self) { choice in
                        Button(choice) { answer(choice) }.buttonStyle(.bordered)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .overlay(alignment: .leading) { Capsule().fill(.orange).frame(width: 3).padding(.vertical, 12) }
                .padding(.top, 18)
        case let .note(text):
            Text(text).font(.callout).foregroundStyle(.secondary).padding(.top, 14)
        }
    }
}

struct DesignLab: View {
    @Environment(\.dismiss) private var dismiss
    @State private var examples = Samples.chats()
    @State private var engine = PreviewMockEngine()
    @State private var index = 1
    var body: some View {
        VStack {
            HStack {
                Text("Design Lab").font(.headline)
                Spacer()
                Picker("样本", selection: $index) {
                    ForEach(examples.indices.prefix(4), id: \.self) { i in Text(examples[i].agent.rawValue).tag(i) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("重置") { examples.forEach(engine.stop); examples = Samples.chats() }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            ConversationView(chat: examples[index], engine: engine) { agent in
                index = examples.firstIndex { $0.agent == agent } ?? 0
            }.id(examples[index].id)
        }.frame(width: 780, height: 590)
    }
}
