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

## 开发习惯

1. 每次完成一个功能板块，需要commit相关的改动，commit 内容用中文写。如果遇到了冲突的文件，则暂停通知并询问用户下一步操作。