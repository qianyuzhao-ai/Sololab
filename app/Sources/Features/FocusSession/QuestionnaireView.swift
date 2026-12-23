import SololabCore
import SwiftUI

struct QuestionnaireView: View {
    let items: [QuestionPromptItem]
    let agent: Agent
    let submit: ((String) -> Void)?

    @State private var page = 0
    @State private var drafts: [Int: QuestionDraft] = [:]
    @State private var hasSubmitted = false
    @FocusState private var editingOther: Bool
    @FocusState private var cardFocused: Bool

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
                    let parsed = Questionnaire.parseOption(item.options[index])
                    choice(
                        indexNumber: index + 1,
                        title: parsed.title,
                        isRecommended: parsed.isRecommended,
                        selected: draft.selected.contains(index),
                        multiple: item.multiSelect
                    ) {
                        guard !hasSubmitted else { return }
                        editingOther = false
                        cardFocused = true
                        drafts[page, default: QuestionDraft()].toggle(index, multiple: item.multiSelect)
                    }
                }
                if !item.options.isEmpty {
                    let otherNumber = item.options.count <= 8 ? item.options.count + 1 : nil
                    choice(
                        indexNumber: otherNumber,
                        title: "其他",
                        isRecommended: false,
                        selected: draft.usesOther,
                        multiple: item.multiSelect
                    ) {
                        guard !hasSubmitted else { return }
                        drafts[page, default: QuestionDraft()].toggleOther(multiple: item.multiSelect)
                        let activeOther = drafts[page]?.usesOther == true
                        editingOther = activeOther
                        if !activeOther {
                            cardFocused = true
                        }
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
                        .disabled(hasSubmitted)
                        .id(page)
                }
            }

            HStack(spacing: DS.Space.sm) {
                Text("第 \(page + 1) / \(items.count) 题")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .monospacedDigit()

                if !item.options.isEmpty {
                    Text("1–\(min(9, item.options.count + 1)) 快选 · ⏎ 确定")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: DS.Space.sm)
                if items.count > 1 {
                    ActionButton("上一题") {
                        editingOther = false
                        cardFocused = true
                        page -= 1
                    }
                    .disabled(page == 0 || hasSubmitted)
                }
                if page + 1 < items.count {
                    ActionButton("下一题") {
                        editingOther = false
                        cardFocused = true
                        page += 1
                    }
                    .disabled(draft.answer(for: item) == nil || hasSubmitted)
                } else {
                    ActionButton(hasSubmitted ? "已提交" : "提交答案", variant: .primary) {
                        submitOnce(message)
                    }
                    .disabled(message == nil || submit == nil || hasSubmitted)
                }
            }
        }
        .focusable()
        .focused($cardFocused)
        .focusEffectDisabled()
        .onKeyPress { press in
            handleKeyPress(press)
        }
    }

    private func submitOnce(_ message: String?) {
        guard !hasSubmitted, let message, let submit else { return }
        hasSubmitted = true
        editingOther = false
        submit(message)
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !hasSubmitted, press.modifiers.isEmpty else { return .ignored }
        let mapped: QuestionnaireKey? = {
            switch press.key {
            case .escape:
                return .escape
            case .leftArrow:
                return .previousPage
            case .rightArrow:
                return .nextPage
            case .return:
                return .confirmOrSubmit
            default:
                if press.characters.count == 1,
                   let digit = press.characters.first?.wholeNumberValue,
                   (1...9).contains(digit) {
                    return .digit(digit)
                }
                return nil
            }
        }()
        guard let key = mapped else { return .ignored }
        let outcome = Questionnaire.handleKey(
            key,
            items: items,
            page: &page,
            drafts: &drafts,
            editingOther: editingOther
        )
        switch outcome {
        case .unhandled:
            return .ignored
        case .handled:
            return .handled
        case let .focusOther(focusOther):
            editingOther = focusOther
            if !focusOther {
                cardFocused = true
            }
            return .handled
        case let .submit(msg):
            guard submit != nil else { return .ignored }
            submitOnce(msg)
            return .handled
        }
    }

    private func choice(
        indexNumber: Int?,
        title: String,
        isRecommended: Bool,
        selected: Bool,
        multiple: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = multiple ? "square" : "circle"
        let voiceLabel = isRecommended ? "\(title)，推荐" : title
        return Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                Image(systemName: selected ? "checkmark.\(shape).fill" : shape)
                    .foregroundStyle(selected ? DS.Color.agent(agent) : DS.Color.contentSecondary)

                if let indexNumber, indexNumber <= 9 {
                    Text("\(indexNumber).")
                        .font(DS.Typography.captionMedium.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                Text(title)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                if isRecommended {
                    Text("推荐")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.agent(agent))
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.xxs)
                        .background(
                            selected ? DS.Color.surfaceRaised : DS.Color.surfaceSelected,
                            in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                        )
                }
            }
            .font(DS.Typography.control)
            .padding(DS.Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? DS.Color.surfaceSelected : DS.Color.surfaceRaised,
                        in: .rect(cornerRadius: DS.Radius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(hasSubmitted)
        .accessibilityLabel(voiceLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
