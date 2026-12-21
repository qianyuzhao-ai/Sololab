import SwiftUI

// MARK: - Calibrated Agent Identity Badge

struct AgentBadge: View {
    let profile: ACPAgentProfile
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 5 : 6) {
            ZStack {
                RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                    .fill(profile.accent.softFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                            .strokeBorder(profile.accent.subtleBorder, lineWidth: 0.75)
                    )
                Image(systemName: profile.symbol)
                    .font(.system(size: compact ? 10 : 11, weight: .semibold))
                    .foregroundStyle(profile.accent.color)
            }
            .frame(width: compact ? 20 : 22, height: compact ? 20 : 22)

            Text(profile.name)
                .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                .foregroundStyle(SololabPalette.inkPrimary)
                .lineLimit(1)
        }
    }
}

// MARK: - Live Tabular Elapsed Timer

struct ElapsedTimerBadge: View {
    let startDate: Date
    let accent: Color

    var body: some View {
        TimelineView(.periodic(from: startDate, by: 0.1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startDate))
            HStack(spacing: 5) {
                BreathingStatusDot(color: accent, isPulsing: true, size: 6)
                Text(String(format: "%.1fs", elapsed))
                    .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                    .contentTransition(.numericText())
                    .foregroundStyle(SololabPalette.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(SololabPalette.surfaceSubtle)
                    .overlay(Capsule(style: .continuous).strokeBorder(SololabPalette.hairline, lineWidth: 1))
            )
        }
    }
}

// MARK: - Collapsible Reasoning / Thought Block

struct ReasoningDisclosureCard: View {
    let text: String
    let isComplete: Bool
    let durationSeconds: Double?

    @State private var isExpanded: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var headerTitle: String {
        if !isComplete {
            return "Thinking through plan…"
        }
        if let dur = durationSeconds {
            return String(format: "Thought for %.1fs", dur)
        }
        return "Reasoning"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isComplete ? SololabPalette.inkTertiary : SololabPalette.inkSecondary)

                    ShimmerText(
                        text: headerTitle,
                        isActive: !isComplete,
                        font: SololabType.caption,
                        baseColor: isComplete ? SololabPalette.inkSecondary : SololabPalette.inkPrimary
                    )

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .rotationEffect(.degrees(isExpanded || !isComplete ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.99, cornerRadius: 8))

            if isExpanded || !isComplete {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(SololabPalette.hairlineStrong)
                        .frame(width: 2)
                        .padding(.vertical, 2)

                    Text(text.isEmpty ? "Analyzing workspace context…" : text)
                        .font(.system(size: 12.5, weight: .regular))
                        .lineSpacing(3.5)
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .padding(.bottom, 10)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                .fill(SololabPalette.surfaceSubtle.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                        .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                )
        )
    }
}

// MARK: - Expandable ACP Tool Call Row

struct ToolCallRowView: View {
    let tool: ACPToolCall

    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    statusGlyph
                        .frame(width: 16, height: 16)

                    Image(systemName: tool.kind.icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SololabPalette.inkSecondary)

                    Text(tool.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .lineLimit(1)

                    if let added = tool.addedLines, let removed = tool.removedLines {
                        HStack(spacing: 4) {
                            Text("+\(added)")
                                .foregroundStyle(SololabPalette.statusSuccess)
                            Text("-\(removed)")
                                .foregroundStyle(SololabPalette.statusError)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(SololabPalette.surfaceSubtle))
                    }

                    Spacer(minLength: 6)

                    if let ms = tool.durationMs {
                        Text("\(ms)ms")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit())
                            .foregroundStyle(SololabPalette.inkTertiary)
                    } else if tool.status == .running {
                        Text("Running")
                            .font(SololabType.micro)
                            .foregroundStyle(SololabPalette.statusRunning)
                    } else if tool.status == .awaitingApproval {
                        Text("Approval")
                            .font(SololabType.micro)
                            .foregroundStyle(SololabPalette.statusApproval)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.99, cornerRadius: 8))

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let path = tool.targetPath {
                        HStack(spacing: 5) {
                            Image(systemName: "folder")
                                .font(.system(size: 10))
                            Text(path)
                                .font(SololabType.monoSmall)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(SololabPalette.inkTertiary)
                    }

                    if let cmd = tool.commandPreview {
                        Text("$ \(cmd)")
                            .font(SololabType.monoSmall)
                            .foregroundStyle(SololabPalette.inkPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(SololabPalette.codeBlockBackground)
                            )
                    }

                    if let output = tool.outputPreview {
                        Text(output)
                            .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                            .foregroundStyle(SololabPalette.inkSecondary)
                            .lineSpacing(2.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                .fill(SololabPalette.canvasElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                        .strokeBorder(
                            tool.status == .awaitingApproval ? SololabPalette.approvalBorder : SololabPalette.hairline,
                            lineWidth: 1
                        )
                )
        )
    }

    @ViewBuilder
    private var statusGlyph: some View {
        switch tool.status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.8)
        case .awaitingApproval:
            BreathingStatusDot(color: SololabPalette.statusApproval, isPulsing: true, size: 6.5)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(SololabPalette.statusSuccess)
                .transition(.scale(scale: 0.7).combined(with: .opacity))
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(SololabPalette.statusApproval)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(SololabPalette.statusError)
        }
    }
}

// MARK: - Interactive ACP Permission Approval Card

struct PermissionApprovalCard: View {
    let request: ACPPermissionRequest
    let onDecide: (PermissionDecision) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let decision = request.decision {
                HStack(spacing: 8) {
                    Image(systemName: decision == .deny ? "hand.raised.fill" : "checkmark.shield.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(decision == .deny ? SololabPalette.statusError : SololabPalette.statusSuccess)
                    Text("\(request.title) · \(decision.label)")
                        .font(SololabType.caption)
                        .foregroundStyle(SololabPalette.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                        .fill(SololabPalette.surfaceSubtle)
                        .overlay(
                            RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                                .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                        )
                )
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SololabPalette.statusApproval)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(request.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(SololabPalette.inkPrimary)
                            Text("ACP Permission Request")
                                .font(SololabType.micro)
                                .foregroundStyle(SololabPalette.statusApproval)
                        }
                        Spacer()
                    }

                    Text("$ \(request.command)")
                        .font(SololabType.monoSmall)
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(SololabPalette.canvasElevated.opacity(0.85))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                                )
                        )

                    Text(request.reason)
                        .font(.system(size: 12))
                        .foregroundStyle(SololabPalette.inkSecondary)

                    HStack(spacing: 8) {
                        Button {
                            withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                                onDecide(.allowOnce)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("Allow Once")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(TactilePillButtonStyle(
                            fill: SololabPalette.inkPrimary,
                            foreground: SololabPalette.canvasElevated,
                            border: .clear
                        ))

                        Button {
                            withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                                onDecide(.allowSession)
                            }
                        } label: {
                            Text("Allow Session")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(TactilePillButtonStyle(
                            fill: SololabPalette.canvasElevated,
                            foreground: SololabPalette.inkPrimary,
                            border: SololabPalette.hairlineStrong
                        ))

                        Spacer()

                        Button {
                            withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                                onDecide(.deny)
                            }
                        } label: {
                            Text("Deny")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SololabPalette.statusError)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(TactileButtonStyle(cornerRadius: 8))
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(SololabPalette.approvalSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(SololabPalette.approvalBorder, lineWidth: 1)
                        )
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
    }
}
