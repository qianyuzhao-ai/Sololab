import SwiftUI

struct Composer: View {
    @Bindable var chat: Conversation
    let engine: any CoreEngineClient
    let selectAgent: (Agent) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 28
    private var busy: Bool { chat.running || chat.waiting }
    private var disabled: Bool { !busy && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !chat.files.isEmpty {
                HStack {
                    ForEach(chat.files, id: \.self) { file in
                        Button { chat.files.removeAll { $0 == file } } label: {
                            HStack { Text(file); Image(systemName: "xmark") }.font(.caption).padding(6)
                                .background(.primary.opacity(0.06), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text("向 \(chat.agent.rawValue) 提问…").foregroundStyle(.secondary).font(.system(size: 15))
                        .allowsHitTesting(false)
                }
                Editor(text: $chat.draft, height: $height) { engine.send(chat) }
                    .frame(height: height)
            }.padding(.horizontal, 4)
            HStack(spacing: 12) {
                Menu {
                    ForEach(["MessageView.swift", "App.swift", "Package.swift"], id: \.self) { file in
                        Button(file) { chat.files.append(file) }.disabled(chat.files.contains(file))
                    }
                } label: { Image(systemName: "at").font(.system(size: 16)).frame(width: 26, height: 26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("附加模拟文件")
                Menu {
                    if !chat.blocks.isEmpty { Text("切换将新建会话") }
                    ForEach(Agent.allCases, id: \.self) { agent in
                        Button(agent.rawValue) { selectAgent(agent) }.disabled(agent == chat.agent)
                    }
                } label: {
                    HStack(spacing: 7) {
                        chat.agent.dot
                        Text(chat.agent.rawValue).fontWeight(.medium)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(busy)
                Spacer()
                Button {
                    if busy { engine.stop(chat) } else { engine.send(chat) }
                } label: {
                    Image(systemName: busy ? "stop.fill" : "arrow.up")
                        .font(.system(size: busy ? 12 : 16, weight: .semibold))
                        .foregroundStyle(scheme == .dark ? .black : .white)
                        .frame(width: 32, height: 32)
                        .background(.primary.opacity(disabled ? 0.22 : 0.93), in: Circle())
                }.buttonStyle(.plain).disabled(disabled).accessibilityLabel(busy ? "停止" : "发送")
            }
        }
        .padding(14)
        .background(scheme == .dark ? Color(white: 0.145) : .white, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(scheme == .dark ? 0.10 : 0)))
        .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.075), radius: 15, y: 5)
    }
}

private struct Editor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let submit: () -> Void

    final class Delegate: NSObject, NSTextViewDelegate {
        var owner: Editor
        init(_ owner: Editor) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner.text = view.string
        }
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !view.hasMarkedText() else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                view.insertNewlineIgnoringFieldEditor(nil)
            } else {
                owner.submit()
            }
            return true
        }
    }

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let view = NSTextView()
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.textContainer?.lineFragmentPadding = 0
        view.font = .systemFont(ofSize: 15)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        scroll.documentView = view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text && !view.hasMarkedText() { view.string = text }
        DispatchQueue.main.async {
            guard let container = view.textContainer, let layout = view.layoutManager else { return }
            layout.ensureLayout(for: container)
            let used = max(layout.usedRect(for: container).height, layout.extraLineFragmentRect.maxY)
            let next = min(112, max(28, ceil(used) + 2))
            if height != next { height = next }
        }
    }
}
