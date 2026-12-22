import SwiftUI

struct DesignLab: View {
    private enum LabSection: Int, CaseIterable {
        case sidebar = 0
        case kitchenSink = 1
    }

    @Environment(\.dismiss) private var dismiss
    @State private var activeSection: LabSection = .sidebar
    @State private var appearanceMode = 0

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case 1: .light
        case 2: .dark
        default: nil
        }
    }

    private var themeBinding: Binding<ColorScheme?> {
        Binding(
            get: { preferredScheme },
            set: { next in
                switch next {
                case .light: appearanceMode = 1
                case .dark: appearanceMode = 2
                case nil: appearanceMode = 0
                @unknown default: appearanceMode = 0
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.lg) {
                Text("Design Lab")
                    .font(DS.Typography.title)
                    .tracking(DS.Typography.titleTracking)
                    .foregroundStyle(DS.Color.contentPrimary)

                Picker("调试视图", selection: $activeSection) {
                    Text("Sidebar 预览").tag(LabSection.sidebar)
                    Text("规范总览").tag(LabSection.kitchenSink)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()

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
            .background(DS.Color.surfaceCanvas)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            switch activeSection {
            case .sidebar:
                SidebarLabView(theme: themeBinding)
            case .kitchenSink:
                ScrollView {
                    KitchenSinkDocument()
                }
            }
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
