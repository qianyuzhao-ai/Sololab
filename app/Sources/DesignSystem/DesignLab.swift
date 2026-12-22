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
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.md) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("Sololab Kitchen Sink · Design Lab")
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Text("实时读取 DESIGN.md 生成角色与全部 6 个基础组件极限态")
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
            .padding(.horizontal, DS.Space.xxl)
            .padding(.vertical, DS.Space.lg)
            .background(DS.Color.surfaceCanvas)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            ScrollView {
                KitchenSinkDocument()
            }
        }
        .background(DS.Color.surfaceCanvas)
        .frame(minWidth: 960, idealWidth: 1120, maxWidth: .infinity, minHeight: 680, idealHeight: 820, maxHeight: .infinity)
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
