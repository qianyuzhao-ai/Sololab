import SwiftUI

struct ScreenshotToolbarActions {
    let onSelectTool: (AnnotationTool) -> Void
    let onSelectWeight: (AnnotationStrokeWeight) -> Void
    let onSelectColor: (AnnotationPaletteColor) -> Void
    let onToggleHighlightFill: () -> Void
    let onToggleTextPill: () -> Void
    let onSelectRedactionStyle: (ScreenshotRedactionStyle) -> Void
    let onSelectRedactionGeometry: (RedactionGeometryMode) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onToggleTranslate: () -> Void
    let onSave: () -> Void
    let onCopy: () -> Void
    let onCancel: () -> Void
    let onPrimaryConfirm: () -> Void
}

struct ScreenshotToolbarView: View {
    static let secondaryRowHeight: CGFloat = DS.Size.controlMd + DS.Space.xs
    static let rowSpacing: CGFloat = DS.Space.sm

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let activeTool: AnnotationTool?
    let activeWeight: AnnotationStrokeWeight
    let activeColor: AnnotationPaletteColor
    let highlightFillEnabled: Bool
    let textPillBackgroundEnabled: Bool
    let redactionStyle: ScreenshotRedactionStyle
    let redactionGeometry: RedactionGeometryMode
    let canUndo: Bool
    let canRedo: Bool
    let translationEnabled: Bool
    let isTranslationVisible: Bool
    let canAttachToConversation: Bool
    var secondaryBarAbove: Bool = false
    let actions: ScreenshotToolbarActions

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            if secondaryBarAbove, let activeTool {
                secondaryToolbarRow(for: activeTool)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            mainToolbarRow

            if !secondaryBarAbove, let activeTool {
                secondaryToolbarRow(for: activeTool)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion), value: activeTool)
    }

    private var mainToolbarRow: some View {
        HStack(spacing: DS.Space.xs) {
            toolButtons

            barDivider

            IconButton("arrow.uturn.backward", label: "撤销标注（⌘Z）") {
                actions.onUndo()
            }
            .disabled(!canUndo)
            .help("撤销  ⌘Z")

            IconButton("arrow.uturn.forward", label: "重做标注（⇧⌘Z）") {
                actions.onRedo()
            }
            .disabled(!canRedo)
            .help("重做  ⇧⌘Z")

            if translationEnabled {
                barDivider
                selectedIconWrapper(isSelected: isTranslationVisible) {
                    IconButton("translate", label: "DeepSeek Flash 屏幕翻译") {
                        actions.onToggleTranslate()
                    }
                    .help("DeepSeek Flash 视觉翻译")
                }
            }

            barDivider

            IconButton("square.and.arrow.down", label: "保存截图（⌘S）") {
                actions.onSave()
            }
            .help("保存到文件  ⌘S")

            IconButton("doc.on.doc", label: "复制截图（⌘C）") {
                actions.onCopy()
            }
            .help("复制到剪贴板  ⌘C")

            IconButton("xmark", label: "取消截图（Esc）") {
                actions.onCancel()
            }
            .help("取消  Esc")

            ActionButton(
                canAttachToConversation ? "贴入对话" : "复制截图",
                systemImage: canAttachToConversation ? "checkmark" : "doc.on.doc",
                variant: .primary,
                size: .compact
            ) {
                actions.onPrimaryConfirm()
            }
            .fixedSize()
            .help(canAttachToConversation ? "合成高清截图并挂入当前对话附件栏  ⏎" : "复制到剪贴板  ⏎")
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: DS.Size.screenshotToolbarHeight)
        .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                .allowsHitTesting(false)
        )
        .dsShadow(DS.Shadow.floating)
    }

    private func secondaryToolbarRow(for tool: AnnotationTool) -> some View {
        toolStyleOptions(for: tool)
            .padding(.horizontal, DS.Space.md)
            .frame(height: Self.secondaryRowHeight)
            .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                    .allowsHitTesting(false)
            )
            .dsShadow(DS.Shadow.floating)
    }

    private var toolButtons: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(AnnotationTool.allCases) { tool in
                selectedIconWrapper(isSelected: activeTool == tool) {
                    IconButton(tool.systemImage, label: "\(tool.title)（\(tool.shortcutDigit)）") {
                        actions.onSelectTool(tool)
                    }
                    .help("\(tool.title)  \(tool.shortcutDigit)")
                }
            }
        }
    }

    @ViewBuilder
    private func toolStyleOptions(for tool: AnnotationTool) -> some View {
        HStack(spacing: DS.Space.sm) {
            // Stroke / granularity weight selector
            HStack(spacing: DS.Space.xxs) {
                ForEach(AnnotationStrokeWeight.allCases) { weight in
                    Button {
                        actions.onSelectWeight(weight)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(activeWeight == weight ? DS.Color.surfaceSelected : Color.clear)
                                .frame(width: DS.Size.swatchRing, height: DS.Size.swatchRing)
                            Circle()
                                .fill(activeWeight == weight ? DS.Color.accent : DS.Color.contentSecondary)
                                .frame(width: weight.indicatorDotSize, height: weight.indicatorDotSize)
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("粗细：\(weight.title)")
                    .accessibilityLabel("线条粗细 \(weight.title)")
                }
            }

            if tool == .rectangle {
                barDivider
                selectedIconWrapper(isSelected: highlightFillEnabled) {
                    IconButton("rectangle.inset.filled", label: "切换半透明荧光填充") {
                        actions.onToggleHighlightFill()
                    }
                    .help(highlightFillEnabled ? "当前：荧光高亮填充" : "切换半透明荧光填充")
                }
            } else if tool == .text {
                barDivider
                selectedIconWrapper(isSelected: textPillBackgroundEnabled) {
                    IconButton("text.bubble", label: "切换文字背景胶囊") {
                        actions.onToggleTextPill()
                    }
                    .help(textPillBackgroundEnabled ? "当前：胶囊色底文字" : "当前：无底描边文字")
                }
            } else if tool == .redact {
                barDivider
                HStack(spacing: DS.Space.xxs) {
                    modeToggleChip(
                        title: ScreenshotRedactionStyle.mosaic.title,
                        selected: redactionStyle == .mosaic
                    ) {
                        actions.onSelectRedactionStyle(.mosaic)
                    }
                    modeToggleChip(
                        title: ScreenshotRedactionStyle.blur.title,
                        selected: redactionStyle == .blur
                    ) {
                        actions.onSelectRedactionStyle(.blur)
                    }
                }
                barDivider
                HStack(spacing: DS.Space.xxs) {
                    modeToggleChip(
                        title: RedactionGeometryMode.rectangle.title,
                        selected: redactionGeometry == .rectangle
                    ) {
                        actions.onSelectRedactionGeometry(.rectangle)
                    }
                    modeToggleChip(
                        title: RedactionGeometryMode.brush.title,
                        selected: redactionGeometry == .brush
                    ) {
                        actions.onSelectRedactionGeometry(.brush)
                    }
                }
            }

            if tool.usesColorPalette {
                barDivider
                HStack(spacing: DS.Space.xs) {
                    ForEach(AnnotationPaletteColor.allCases) { swatch in
                        Button {
                            actions.onSelectColor(swatch)
                        } label: {
                            ZStack {
                                if activeColor == swatch {
                                    Circle()
                                        .strokeBorder(DS.Color.accent, lineWidth: 1.5)
                                        .frame(width: DS.Size.swatchRing, height: DS.Size.swatchRing)
                                }
                                Circle()
                                    .fill(swatch.swiftUIColor)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                                    )
                                    .frame(width: DS.Size.screenshotSwatchDot, height: DS.Size.screenshotSwatchDot)
                            }
                            .frame(width: DS.Size.swatchRing, height: DS.Size.swatchRing)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(swatch.title)
                        .accessibilityLabel("颜色：\(swatch.title)")
                    }
                }
            }
        }
    }

    private func selectedIconWrapper<Content: View>(
        isSelected: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            if isSelected {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(DS.Color.surfaceSelected)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(DS.Color.accent, lineWidth: 1)
                    )
                    .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
                    .allowsHitTesting(false)
            }
            content()
        }
    }

    private func modeToggleChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(selected ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                .padding(.horizontal, DS.Space.sm)
                .padding(.vertical, DS.Space.xs)
                .background(
                    selected ? DS.Color.surfaceSelected : Color.clear,
                    in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var barDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(width: 0.5, height: DS.Size.iconLg)
            .padding(.horizontal, DS.Space.xxs)
    }
}
