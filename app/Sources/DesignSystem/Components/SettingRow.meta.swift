extension ComponentMeta {
    static let settingRow = ComponentMeta(
        component: "SettingRow",
        whenNotToUse: [
            WhenNotToUse(
                when: "构建侧边栏的项目文件树或对话历史导航列表时",
                why: "SettingRow 是左标签加右控件的键值配置行，不是整行可点击切换焦点的导航项。",
                instead: "SidebarRow"
            )
        ],
        limits: ComponentLimits(maxLabelChars: 28),
        aliases: ["FormRow", "PreferenceRow"],
        replaces: ["setting HStack"],
        allowedModifiers: [
            "frame",
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"SettingRow("流式输出自动跟随", subtitle: "生成新内容时保持滚动到底部") { Toggle("", isOn: $follow).labelsHidden() }"#
    )
}
