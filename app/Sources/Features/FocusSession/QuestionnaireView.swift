import SololabCore
import SwiftUI

struct QuestionnaireView: View {
    let items: [QuestionPromptItem]
    let agent: Agent
    let submit: ((String) -> Void)?

    @State private var page = 0
    @State private var drafts: [Int: QuestionDraft] = [:]
    @FocusState private var editingOther: Bool

    var body: some View {
        let item = items[page]
        let draft = drafts[page] ?? QuestionDraft()
        let message = Questionnaire.message(for: items, drafts: drafts)
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                Text(item.question)
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: DS.Space.sm)
                Text(item.options.isEmpty ? "自由输入" : item.multiSelect ? "多选" : "单选")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(item.options.indices, id: \.self) { index in
                    choice(item.options[index], selected: draft.selected.contains(index), multiple: item.multiSelect) {
                        editingOther = false
                        drafts[page, default: QuestionDraft()].toggle(index, multiple: item.multiSelect)
                    }
                }
                if !item.options.isEmpty {
                    choice("其他", selected: draft.usesOther, multiple: item.multiSelect) {
                        drafts[page, default: QuestionDraft()].toggleOther(multiple: item.multiSelect)
                        editingOther = drafts[page]?.usesOther == true
                    }
                }
                if item.options.isEmpty || draft.usesOther {
                    TextEditor(text: Binding(
                        get: { [page] in drafts[page]?.other ?? "" },
                        set: { [page] in drafts[page, default: QuestionDraft()].other = $0 }
                    ))
                        .scrollContentBackground(.hidden)
                        .frame(height: DS.Size.controlMd + DS.Space.xl)
                        .accessibilityLabel("输入你的答案")
                        .overlay(alignment: .topLeading) {
                            if draft.other.isEmpty {
                                Text("输入你的答案")
                                    .font(DS.Typography.control)
                                    .foregroundStyle(DS.Color.contentTertiary)
                                    .padding(DS.Space.xs)
                                    .allowsHitTesting(false)
                            }
                        }
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .padding(DS.Space.md)
                        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.sm))
                        .focused($editingOther)
                        .id(page)
                }
            }

            HStack(spacing: DS.Space.sm) {
                Text("第 \(page + 1) / \(items.count) 题")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .monospacedDigit()
                Spacer(minLength: DS.Space.sm)
                if items.count > 1 {
                    ActionButton("上一题") {
                        editingOther = false
                        page -= 1
                    }
                    .disabled(page == 0)
                }
                if page + 1 < items.count {
                    ActionButton("下一题") {
                        editingOther = false
                        page += 1
                    }
                    .disabled(draft.answer(for: item) == nil)
                } else {
                    ActionButton("提交答案", variant: .primary) {
                        if let message { submit?(message) }
                    }
                    .disabled(message == nil || submit == nil)
                }
            }
        }
    }

    private func choice(_ title: String, selected: Bool, multiple: Bool, action: @escaping () -> Void) -> some View {
        let shape = multiple ? "square" : "circle"
        return Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                Image(systemName: selected ? "checkmark.\(shape).fill" : shape)
                    .foregroundStyle(selected ? DS.Color.agent(agent) : DS.Color.contentSecondary)
                Text(title)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DS.Typography.control)
            .padding(DS.Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? DS.Color.surfaceSelected : DS.Color.surfaceRaised,
                        in: .rect(cornerRadius: DS.Radius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
