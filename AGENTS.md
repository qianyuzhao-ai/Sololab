# Sololab Agent Guidelines

## Design System Rules (macOS Swift / SwiftUI)

1. **Single Source of Truth**: Read `DESIGN.md` before writing or modifying any SwiftUI view. Never hardcode colors (`Color(red:...)`, `.orange`, `.secondary`, `.primary.opacity(...)`), font sizes (`.system(size:)`), corner radii, shadows, or off-grid spacing numbers. Use `DS.Color.*`, `DS.Typography.*`, `DS.Radius.*`, `DS.Space.*`, `DS.Size.*`, `.dsShadow(DS.Shadow.*)`, and `DS.Motion.*`.
2. **Dark Mode**: Never branch on `colorScheme == .dark` for colors or borders in UI code. Semantic roles in `DS.Color` resolve Light and Dark appearances automatically via AppKit.
3. **Reusable Components**: Check `app/Sources/DesignSystem/Components/*.meta.swift` (`IconButton`, `ActionButton`, `AgentBadge`, `SearchField`, `ContextPill`, `SettingRow`, `SidebarRow`) before building UI. Respect each component's `whenNotToUse`, `limits` (`maxLabelChars`, `maxPerView`), `replaces`, and `allowedModifiers`. Do not attach visual restyling modifiers (`.padding`, `.frame`, `.background`, `.foregroundStyle`, `.font`, `.shadow`, etc.) directly onto reusable components.
4. **Mandatory Validation After Every Edit**:
   - After editing `DESIGN.md`, regenerate tokens with:
     `swift scripts/ds-theme.swift`
   - After editing any `.swift` UI file, always run:
     `swift scripts/ds-validate.swift && swift build --package-path app`

## CLI 接入约束

Sololab 与任何 CLI 的连接只能通过 ACP（Agent Client Protocol）。新增功能、调试脚本和自动化测试都必须遵循[连接规则](docs/V1/acp-compatibility.md#连接规则)。禁止绕过 ACP 调用普通 CLI 命令、直接请求模型服务或读取 CLI 的私有历史与凭据。能力不足时明确报错，保留本地数据，禁止非 ACP 回退。

## 开发习惯

1. 每次完成一个功能板块，需要commit相关的改动，commit 内容用中文写。如果遇到了冲突的文件，则暂停通知并询问用户下一步操作。
2. 每次调整应用版本号时，同步更新仓库根目录的 `CHANGELOG.md`。按版本倒序记录发布日期、新增功能、改进和修复，保留旧版本记录，并与版本号变更一起提交。
