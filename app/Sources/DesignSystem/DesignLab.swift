import SwiftUI

struct DesignLab: View {
    @Environment(\.dismiss) private var dismiss
    @State private var appearanceMode = 0

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case 1: .light
        case 2: .dark
        default: nil
        }
    }

    var body: some View {
        ScrollView {
            KitchenSinkDocument()
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: DS.Space.lg) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("设计系统规范总览")
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Text("实时读取 DESIGN.md 语义 Token、Liquid Glass 材质、组件契约与双外观对比度")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                Spacer()

                Picker("外观模式", selection: $appearanceMode) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()

                ActionButton("完成", variant: .primary) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.vertical, DS.Space.md)
            .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
            .padding(.horizontal, DS.Space.xl)
            .padding(.top, DS.Space.md)
        }
        .background(DS.Color.surfaceCanvas)
        .frame(minWidth: 1040, idealWidth: 1180, maxWidth: .infinity, minHeight: 720, idealHeight: 820, maxHeight: .infinity)
        .preferredColorScheme(preferredScheme)
    }
}

struct KitchenSinkDocument: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxxl) {
            KitchenSinkColorSection()
            ksDivider
            KitchenSinkTypeSection()
            ksDivider
            KitchenSinkShapeSection()
            ksDivider
            KitchenSinkMotionAndIconsSection()
            ksDivider
            KitchenSinkComponentsSection()
            KitchenSinkComponentStatesSection()
            ksDivider
            KitchenSinkConversationSection()
            ksDivider
            KitchenSinkTogetherSection()
        }
        .padding(DS.Space.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceCanvas)
    }

    private var ksDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }
}
