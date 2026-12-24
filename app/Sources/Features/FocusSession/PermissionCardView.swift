import SololabCore
import SwiftUI

struct PermissionCardView: View {
    let decision: PendingDecision
    let agent: Agent
    var workspaceName: String? = nil
    let answer: (DecisionReply) -> Void
    @State private var submittedChoice: String?
    @State private var showFullDetail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExtensionQuestion: Bool {
        decision.category == .extensionQuestion
    }

    private var indicatorColor: Color {
        isExtensionQuestion ? DS.Color.agent(agent) : DS.Color.statusWarning
    }

    private var categoryTitle: String {
        isExtensionQuestion ? "扩展询问" : "权限确认"
    }

    private var headerSymbol: String {
        isExtensionQuestion ? "questionmark.bubble.fill" : "hand.raised.fill"
    }

    private var stepProgressLabel: String? {
        if decision.batchTotal > 1 {
            return "第 \(decision.stepIndex)/\(decision.batchTotal) 项"
        }
        if decision.stepIndex > 1 {
            return "第 \(decision.stepIndex) 次确认"
        }
        return nil
    }

    private var useVerticalOptions: Bool {
        decision.options.count > 3
            || decision.options.contains {
                $0.label.count > 18
                    || $0.modifiesPersistentRules
                    || (!isExtensionQuestion && ($0.kind == "allow_always" || $0.kind == "reject_always"))
            }
    }

    /// Persistent (`allow_always` / `modifiesPersistentRules`) rules never receive primary highlight per acp-compatibility.md.
    private var primaryOptionIndex: Int? {
        if isExtensionQuestion && decision.options.count > 2 {
            return nil
        }
        return decision.options.firstIndex { opt in
            if opt.modifiesPersistentRules || opt.kind == "allow_always" || opt.kind.hasPrefix("reject") {
                return false
            }
            return opt.kind == "allow_once" || opt.kind.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            headerSection
            previewSection
            optionsSection
        }
        .padding(.leading, DS.Space.xl)
        .padding(.trailing, DS.Space.xl)
        .padding(.vertical, DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            Capsule()
                .fill(indicatorColor)
                .frame(width: DS.Size.accentBarWidth)
                .padding(.vertical, DS.Space.lg)
        }
        .dsShadow(DS.Shadow.floating)
        .onChange(of: decision.token) { _, _ in
            submittedChoice = nil
            showFullDetail = false
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: headerSymbol)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(indicatorColor)

                Text(categoryTitle)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Text("·")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)

                Text(workspaceName.map { "\(agent.rawValue) · \($0)" } ?? agent.rawValue)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if let stepProgressLabel {
                    Text(stepProgressLabel)
                        .font(DS.Typography.captionMedium.monospacedDigit())
                        .foregroundStyle(DS.Color.contentPrimary)
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.xxs)
                        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                }
            }

            Text(decision.title)
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        if !decision.diffs.isEmpty {
            DiffPreviewView(diffs: decision.diffs)
        }
        if let detail = decision.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
            let lines = detail.components(separatedBy: "\n")
            let needsCollapse = lines.count > 6
            let displayed = (!showFullDetail && needsCollapse)
                ? lines.prefix(6).joined(separator: "\n")
                : detail

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                    Text(displayed)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineSpacing(DS.Typography.codeLineSpacing)
                        .textSelection(.enabled)
                        .padding(DS.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if needsCollapse {
                    Button {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            showFullDetail.toggle()
                        }
                    } label: {
                        Text(showFullDetail ? "收起详情" : "查看完整操作详情（共 \(lines.count) 行）")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.horizontal, DS.Space.md)
                            .padding(.bottom, DS.Space.sm)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        }
    }

    @ViewBuilder
    private var optionsSection: some View {
        let primaryIdx = primaryOptionIndex
        if useVerticalOptions {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                ForEach(Array(decision.options.enumerated()), id: \.offset) { index, option in
                    VerticalOptionRow(
                        option: option,
                        isSuggestedOnce: primaryIdx == index,
                        isSubmitting: submittedChoice != nil
                    ) {
                        submit(option.optionId)
                    }
                }
            }
        } else {
            GlassEffectContainer(spacing: DS.Space.md) {
                HStack(spacing: DS.Space.md) {
                    ForEach(Array(decision.options.enumerated()), id: \.offset) { index, option in
                        ActionButton(
                            option.label,
                            variant: variantForCompactOption(option, index: index, primaryIdx: primaryIdx)
                        ) {
                            submit(option.optionId)
                        }
                        .disabled(submittedChoice != nil)
                    }
                }
            }
        }
    }

    private func variantForCompactOption(
        _ option: DecisionChoice,
        index: Int,
        primaryIdx: Int?
    ) -> ActionButton.Variant {
        if primaryIdx == index {
            return .primary
        }
        return .secondary
    }

    private func submit(_ optionId: String) {
        guard submittedChoice == nil else { return }
        submittedChoice = optionId
        answer(DecisionReply(token: decision.token, optionId: optionId))
    }
}

private struct VerticalOptionRow: View {
    let option: DecisionChoice
    let isSuggestedOnce: Bool
    let isSubmitting: Bool
    let action: () -> Void
    @State private var hovered = false

    private var scopeText: String? {
        if let explicit = option.scopeLabel, !explicit.isEmpty {
            return explicit
        }
        if option.kind == "allow_always" {
            return "持续规则"
        }
        return nil
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                    Circle()
                        .fill(
                            option.modifiesPersistentRules
                                ? DS.Color.statusWarning
                                : (isSuggestedOnce ? DS.Color.accent : DS.Color.contentTertiary)
                        )
                        .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)

                    Text(option.label)
                        .font(isSuggestedOnce ? DS.Typography.controlMedium : DS.Typography.control)
                        .foregroundStyle(isSubmitting ? DS.Color.contentTertiary : DS.Color.contentPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let scopeText {
                        if option.modifiesPersistentRules {
                            HStack(spacing: DS.Space.xs) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.statusWarning)
                                    .accessibilityHidden(true)
                                Text(scopeText)
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(DS.Color.contentPrimary)
                            }
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.vertical, DS.Space.xxs)
                            .background(DS.Color.surfaceSelected, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                            .fixedSize()
                        } else {
                            Text(scopeText)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .fixedSize()
                        }
                    }
                }

                if let target = option.scopeTarget, !target.isEmpty {
                    HStack(spacing: DS.Space.xs) {
                        Text("作用对象：")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                        Text(target)
                            .font(DS.Typography.code)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.leading, DS.Size.agentDot + DS.Space.md)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.md)
            .background(
                hovered && !isSubmitting ? DS.Color.surfaceSelected : DS.Color.surfaceSunken,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .onHover { hovered = $0 }
    }
}

struct DecisionRecordRowView: View {
    let receipt: DecisionReceipt

    private var symbolName: String {
        switch receipt.outcome {
        case .selected:
            receipt.category == .extensionQuestion ? "checkmark.bubble" : "checkmark.shield"
        case .cancelled:
            "xmark.circle"
        case .expired:
            "exclamationmark.triangle"
        case .failed:
            "exclamationmark.circle.fill"
        }
    }

    private var summaryText: String {
        let prefix = receipt.category == .extensionQuestion ? "扩展回答" : "权限决策"
        switch receipt.outcome {
        case .selected:
            if let choice = receipt.choice, !choice.isEmpty {
                return "\(prefix)：\(choice) · \(receipt.title)"
            }
            return "\(prefix)已完成 · \(receipt.title)"
        case .cancelled:
            return "已取消\(prefix) · \(receipt.title)"
        case .expired:
            return "连接已断开，请求已失效 · \(receipt.title)"
        case .failed:
            let attempted = receipt.choice.map { "（\($0)）" } ?? ""
            return "决策写回失败\(attempted) · \(receipt.title)"
        }
    }

    private var foregroundColor: Color {
        receipt.outcome == .failed ? DS.Color.statusDanger : DS.Color.contentSecondary
    }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: symbolName)
                .font(DS.Typography.caption)
                .foregroundStyle(receipt.outcome == .failed ? DS.Color.statusDanger : DS.Color.contentTertiary)
                .frame(width: DS.Size.iconLg)

            Text(summaryText)
                .font(DS.Typography.caption)
                .foregroundStyle(foregroundColor)
                .lineLimit(2)

            Spacer(minLength: DS.Space.sm)
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xs)
    }
}
