---
system: Sololab
platform: macOS-27
components:
  folder: app/Sources/DesignSystem/Components
primitives:
  color:
    appkit.underPageBackground: nsColor:underPageBackgroundColor
    appkit.textBackground: nsColor:textBackgroundColor
    appkit.tertiaryFill: nsColor:tertiarySystemFill
    appkit.quaternaryFill: nsColor:quaternarySystemFill
    appkit.secondaryFill: nsColor:secondarySystemFill
    appkit.label: nsColor:labelColor
    appkit.secondaryLabel: nsColor:secondaryLabelColor
    appkit.tertiaryLabel: nsColor:tertiaryLabelColor
    appkit.separator: nsColor:separatorColor
    appkit.accent: swiftui:accentColor
    appkit.gray: nsColor:systemGray
    appkit.green: nsColor:systemGreen
    appkit.blue: nsColor:systemBlue
    appkit.indigo: nsColor:systemIndigo
    appkit.yellow: nsColor:systemYellow
    rose.light: "#DE6B8A"
    rose.dark: "#ED7E9C"
    appkit.orange: nsColor:systemOrange
    appkit.red: nsColor:systemRed
    ghost.ink: "#090B19"
    ghost.edge: "#4055DE"
    ghost.edgeDark: "#657BFF"
    ghost.base: "#DFE4FB"
    notch.blue: "#A0BFFE"
    notch.mint: "#74DEC9"
    notch.fade: "#648DFD66"
    notch.black: "#000000"
    notch.base: "#1B1F2B"
    notch.track: "#FFFFFF28"
    notch.cell: "#FFFFFF12"
    notch.primaryInk: "#111318"
    notch.keycap: "#FFFFFF1F"
    notch.keycapOnPrimary: "#00000014"
    capture.scrim: "#00000073"
    capture.hudBg: "#111318D9"
    neutral.white: "#FFFFFF"
    neutral.shellDark: "#141416"
    neutral.raisedDark: "#282828"
    rim.light: "#00000012"
    rim.dark: "#FFFFFF1A"
    pine.light: "#23806E"
    pine.dark: "#34A892"
    terracotta.light: "#C96442"
    terracotta.dark: "#E07A57"
    cobalt.light: "#1E6AE1"
    cobalt.dark: "#4D8FF7"
    iris.light: "#5856D6"
    iris.dark: "#7D7AFF"
    folderWash.greenLight: "#1E9E5A1E"
    folderWash.greenDark: "#2AC77026"
    folderWash.blueLight: "#0A7AFF1E"
    folderWash.blueDark: "#3395FF26"
    folderWash.purpleLight: "#5E5CE61E"
    folderWash.purpleDark: "#7D7AFF26"
    folderWash.yellowLight: "#D99B0021"
    folderWash.yellowDark: "#FFD60A24"
    folderWash.pinkLight: "#DE5B821E"
    folderWash.pinkDark: "#FF648226"
    folderWash.redLight: "#E03E3E1E"
    folderWash.redDark: "#FF4F4F26"
    folderWash.orangeLight: "#E06D3624"
    folderWash.orangeDark: "#FF8C4226"
    diff.addedLight: "#1E9E5A1A"
    diff.addedDark: "#2AC77022"
    diff.removedLight: "#E03E3E1A"
    diff.removedDark: "#FF4F4F22"
roles:
  color:
    quota-short:
      light: notch.blue
      dark: notch.blue
    quota-week:
      light: notch.mint
      dark: notch.mint
    quota-fade:
      light: notch.fade
      dark: notch.fade
    notch-top:
      light: notch.black
      dark: notch.black
    notch-track:
      light: notch.track
      dark: notch.track
    notch-cell:
      light: notch.cell
      dark: notch.cell
    notch-bottom:
      light: notch.base
      dark: notch.base
    notch-primary-surface:
      light: neutral.white
      dark: neutral.white
    notch-primary-ink:
      light: notch.primaryInk
      dark: notch.primaryInk
    notch-keycap:
      light: notch.keycap
      dark: notch.keycap
    notch-keycap-on-primary:
      light: notch.keycapOnPrimary
      dark: notch.keycapOnPrimary
    capture-scrim:
      light: capture.scrim
      dark: capture.scrim
    capture-selection-border:
      light: neutral.white
      dark: neutral.white
    capture-hud-bg:
      light: capture.hudBg
      dark: capture.hudBg
    capture-hud-ink:
      light: neutral.white
      dark: neutral.white
    ghost-ink:
      light: ghost.ink
      dark: ghost.ink
    ghost-edge:
      light: ghost.edge
      dark: ghost.edgeDark
    ghost-highlight:
      light: neutral.white
      dark: neutral.white
    ghost-base:
      light: ghost.base
      dark: ghost.base
    surface-shell:
      light: appkit.underPageBackground
      dark: neutral.shellDark
    surface-canvas:
      light: appkit.textBackground
      dark: appkit.textBackground
    surface-sunken:
      light: appkit.tertiaryFill
      dark: appkit.tertiaryFill
    surface-raised:
      light: neutral.white
      dark: neutral.raisedDark
    surface-hover:
      light: appkit.quaternaryFill
      dark: appkit.quaternaryFill
    surface-selected:
      light: appkit.secondaryFill
      dark: appkit.secondaryFill
    content-primary:
      light: appkit.label
      dark: appkit.label
    content-secondary:
      light: appkit.secondaryLabel
      dark: appkit.secondaryLabel
    content-tertiary:
      light: appkit.tertiaryLabel
      dark: appkit.tertiaryLabel
    content-on-accent:
      light: neutral.white
      dark: neutral.white
    border-subtle:
      light: appkit.separator
      dark: appkit.separator
    border-elevated:
      light: rim.light
      dark: rim.dark
    accent:
      light: appkit.accent
      dark: appkit.accent
    status-warning:
      light: appkit.orange
      dark: appkit.orange
    status-permission:
      light: appkit.orange
      dark: appkit.orange
    status-danger:
      light: appkit.red
      dark: appkit.red
    status-success:
      light: appkit.green
      dark: appkit.green
    code-keyword:
      light: iris.light
      dark: iris.dark
    code-string:
      light: pine.light
      dark: pine.dark
    code-number:
      light: terracotta.light
      dark: terracotta.dark
    code-comment:
      light: appkit.secondaryLabel
      dark: appkit.secondaryLabel
    diff-added-bg:
      light: diff.addedLight
      dark: diff.addedDark
    diff-removed-bg:
      light: diff.removedLight
      dark: diff.removedDark
    agent-codex:
      light: pine.light
      dark: pine.dark
    agent-antigravity:
      light: terracotta.light
      dark: terracotta.dark
    agent-grok:
      light: cobalt.light
      dark: cobalt.dark
    agent-pi:
      light: iris.light
      dark: iris.dark
    folder-gray:
      light: appkit.gray
      dark: appkit.gray
    folder-green:
      light: appkit.green
      dark: appkit.green
    folder-blue:
      light: appkit.blue
      dark: appkit.blue
    folder-purple:
      light: appkit.indigo
      dark: appkit.indigo
    folder-yellow:
      light: appkit.yellow
      dark: appkit.yellow
    folder-pink:
      light: rose.light
      dark: rose.dark
    folder-red:
      light: appkit.red
      dark: appkit.red
    folder-orange:
      light: appkit.orange
      dark: appkit.orange
    folder-bg-gray:
      light: appkit.tertiaryFill
      dark: appkit.tertiaryFill
    folder-bg-green:
      light: folderWash.greenLight
      dark: folderWash.greenDark
    folder-bg-blue:
      light: folderWash.blueLight
      dark: folderWash.blueDark
    folder-bg-purple:
      light: folderWash.purpleLight
      dark: folderWash.purpleDark
    folder-bg-yellow:
      light: folderWash.yellowLight
      dark: folderWash.yellowDark
    folder-bg-pink:
      light: folderWash.pinkLight
      dark: folderWash.pinkDark
    folder-bg-red:
      light: folderWash.redLight
      dark: folderWash.redDark
    folder-bg-orange:
      light: folderWash.orangeLight
      dark: folderWash.orangeDark
  typography:
    type-quota-total:
      size: 32
      weight: semibold
      design: default
      lineSpacing: 2
      tracking: 0
    type-quota:
      size: 17
      weight: semibold
      design: default
      lineSpacing: 2
      tracking: 0
    type-metric:
      size: 24
      weight: semibold
      design: default
      lineSpacing: 2
      tracking: 0
    type-title:
      size: 15
      weight: semibold
      design: default
      lineSpacing: 2
      tracking: -0.2
    type-body-reading:
      size: 14
      weight: regular
      design: default
      lineSpacing: 6
      tracking: 0
    type-control:
      size: 13
      weight: regular
      design: default
      lineSpacing: 2
      tracking: 0
    type-code:
      size: 12
      weight: regular
      design: monospaced
      lineSpacing: 4
      tracking: 0
    type-caption:
      size: 11
      weight: regular
      design: default
      lineSpacing: 2
      tracking: 0
  radius:
    radius-cell: 2
    radius-xs: 6
    radius-sm: 8
    radius-md: 12
    radius-lg: 14
    radius-xl: 16
    radius-xxl: 20
    radius-full: 999
  space:
    space-xxs: 2
    space-xs: 4
    space-sm: 6
    space-md: 8
    space-lg: 12
    space-xl: 16
    space-xxl: 24
    space-xxxl: 32
  size:
    control-sm: 28
    control-md: 32
    row-sidebar: 34
    bar-top: 44
    window-min-width: 480
    window-min-height: 460
    compact-reading-threshold: 560
    sidebar-auto-collapse-width: 680
    sidebar-width: 240
    sidebar-min-width: 200
    sidebar-max-width: 360
    resize-handle-width: 6
    four-column-min-width: 1440
    embedded-tree-auto-collapse-width: 960
    right-panel-maximize-threshold: 600
    conversation-split-default-width: 404
    conversation-split-min-width: 280
    right-panel-min-width: 260
    embedded-tree-width: 248
    embedded-tree-min-width: 168
    embedded-tree-max-width: 480
    launchpad-compact-threshold: 380
    workbench-tabbar-height: 52
    workbench-subheader-height: 38
    collapsed-sidebar-title-inset: 136
    fullscreen-collapsed-title-inset: 56
    file-icon-width: 20
    launchpad-max-width: 560
    inspector-reading-min-width: 520
    right-sidebar-indicator: 6
    workspace-preview-line-height: 20
    workspace-preview-gutter-width: 56
    workspace-preview-find-width: 240
    reading-max-width: 720
    conversation-bottom-buffer: 140
    traffic-light-inset: 76
    agent-dot: 7
    icon-sm: 11
    icon-md: 14
    icon-lg: 16
    editor-min-height: 24
    editor-max-height: 112
    attachment-preview-width: 96
    attachment-preview-height: 68
    accent-bar-width: 3
    guide-line-width: 2
    diff-gutter-width: 18
    tool-detail-max-height: 240
    swatch-dot: 18
    swatch-ring: 24
    menu-width: 244
    launch-art-width: 200
    launch-art-height: 144
    trend-height: 56
    metric-column: 56
    usage-table-min-width: 496
    quota-width: 748
    quota-height: 392
    quota-meter-height: 25
    quota-cell: 7.5
    quota-trend-height: 88
    quota-wide-trend-height: 48
    pendant-width: 204
    pendant-height: 44
    pendant-drop: 40
    pendant-ghost: 22
    voice-notch-width: 448
    voice-notch-min-height: 156
    voice-notch-max-height: 216
    voice-ghost: 84
    voice-rec-dot: 6
    voice-transcript-max-height: 68
    voice-vocab-editor-height: 88
    screenshot-toolbar-height: 44
    screenshot-loupe-size: 112
    screenshot-handle-size: 8
    screenshot-swatch-dot: 16
    translation-card-width: 360
    translation-card-max-height: 320
    model-popover-width: 384
    model-popover-height: 448
    summary-popover-width: 368
    summary-popover-max-height: 480
    summary-process-list-max-height: 172
  shadow:
    shadow-canvas:
      lightOpacity1: 0.06
      lightRadius1: 4
      lightY1: 1
      lightOpacity2: 0.0
      lightRadius2: 0
      lightY2: 0
      darkOpacity1: 0.24
      darkRadius1: 6
      darkY1: 2
    shadow-popover:
      lightOpacity1: 0.08
      lightRadius1: 3
      lightY1: 1
      lightOpacity2: 0.10
      lightRadius2: 16
      lightY2: 5
      darkOpacity1: 0.36
      darkRadius1: 16
      darkY1: 6
    shadow-floating:
      lightOpacity1: 0.08
      lightRadius1: 2
      lightY1: 1
      lightOpacity2: 0.07
      lightRadius2: 14
      lightY2: 5
      darkOpacity1: 0.36
      darkRadius1: 16
      darkY1: 6
  glass:
    glass-floating:
      variant: regular
      interactive: false
    glass-control:
      variant: regular
      interactive: true
    glass-prominent:
      variant: regular
      tint: accent
      interactive: true
    glass-destructive:
      variant: regular
      tint: status-danger
      interactive: true
    glass-subtle:
      variant: clear
      interactive: true
  motion:
    motion-pendant:
      response: 0.42
      damping: 0.52
    motion-press:
      response: 0.20
      damping: 1.00
    motion-disclosure:
      response: 0.24
      damping: 1.00
    motion-panel:
      response: 0.34
      damping: 0.94
deprecated:
  WorkbenchStyle.sidebarWidth: DS.Size.sidebarWidth
  WorkbenchStyle.readingWidth: DS.Size.readingMaxWidth
  WorkbenchStyle.sidebarMotion: DS.Motion.panel
  WorkbenchStyle.detailMotion: DS.Motion.disclosure
  WorkbenchStyle.canvas: DS.Color.surfaceCanvas
  WorkbenchStyle.shell: DS.Color.surfaceShell
  Agent.tint: DS.Color.agent(_:)
  Agent.dot: DS.Color.agent(_:)
---

# Sololab macOS Design System

Native macOS 27 Liquid Glass design tokens built on SwiftUI Liquid Glass (`NavigationSplitView`, native toolbar glass capsules, `.dsGlass(...)`, `GlassEffectContainer`, `.scrollEdgeEffectStyle(.soft)`), AppKit dynamic semantic colors, concentric continuous corners, and interruptible critically damped springs. Edit this file and run `swift scripts/ds-theme.swift` to regenerate `app/Sources/DesignSystem/DesignTokens.generated.swift`.

## Liquid Glass Architecture (`DS.Glass`)

Follow Apple's macOS 27 Liquid Glass layering hierarchy strictly — never stack glass on top of glass, and keep reading content on clean opaque surfaces:

- **Navigation & Chrome Layer (System Liquid Glass)**: Use native `NavigationSplitView` for the floating Liquid Glass sidebar, native window `.toolbar` for Liquid Glass button clusters, and `.scrollEdgeEffectStyle(.soft, for: .all)` where scrollable content passes underneath floating glass chrome.
- **Content Layer (Opaque / Solid)**: Keep `surface-canvas` (conversation reading stage) and `surface-sunken` (prompt blocks, code blocks, expanded tool outputs, search fields) solid and calm — never apply `.dsGlass` to prose or inline content blocks.
- **glass-floating** (`.regular`): Floating interactive container surfaces above the canvas or window.
  - Use: Floating `Composer`, floating context menu panels, transient overlays.
  - Avoid: Message bubbles, code blocks, or nested elements already inside a Liquid Glass container.
- **glass-control** (`.regular.interactive()`): Interactive floating controls with pointer lensing and press feedback.
  - Use: Floating secondary `ActionButton` pills (e.g., "回到最新"), floating glass action capsules.
- **glass-prominent** (`.regular.tint(accent).interactive()`): Primary tinted Liquid Glass CTA.
  - Use: Primary `ActionButton` (Send, Done, primary approval action).
- **glass-destructive** (`.regular.tint(status-danger).interactive()`): Destructive tinted Liquid Glass CTA.
  - Use: Destructive `ActionButton` (Stop generation, reject destructive command).
- **glass-subtle** (`.clear.interactive()`): Lightweight clear glass surface for low-emphasis floating icon controls or auxiliary pills.
- **Accessibility**: `.dsGlass(...)` automatically honors `@Environment(\.accessibilityReduceTransparency)`, degrading cleanly to opaque semantic `DS.Color` surfaces with `border-elevated` rims.

## Color Roles (`DS.Color`)

- **ghost-ink**, **ghost-edge**, **ghost-highlight**, **ghost-base**: Terminal ghost artwork on the launch screen.
- **surface-shell**: Window under-page shell and translucent sidebar base (Light `NSColor.underPageBackgroundColor`, Dark calibrated `#141416` recessed behind `#1E1E1E` canvas).
  - Use: Root window shell behind the framed canvas and sidebar region.
- **surface-canvas**: Primary conversation reading stage (`NSColor.textBackgroundColor`).
  - Use: Main focus conversation canvas and standalone inspector sheets.
- **surface-sunken**: Borderless recessed well (`NSColor.tertiarySystemFill`).
  - Use: User prompt blocks, code blocks, expanded tool outputs, sidebar search field.
  - Avoid: Adding borders or shadows on top of `surface-sunken` — nested boxes create visual noise; rely on background contrast alone, or use `surface-raised` for floating layers.
- **surface-raised**: Elevated interactive layer floating above the canvas.
  - Use: Floating composer, permission approval cards, transient popovers.
  - Avoid: Inline prompt blocks or code blocks inside the message stream — elevation competes with the composer; use `surface-sunken` instead.
- **surface-hover**: Subtle pointer hover fill for borderless controls (`NSColor.quaternarySystemFill`).
  - Use: Hovered `IconButton`, unselected sidebar rows, hovered activity timeline rows.
  - Avoid: Persistent selection states — hover contrast is too subtle to hold location; use `surface-selected` instead.
- **surface-selected**: Persistent active selection and lightweight chip background (`NSColor.secondarySystemFill`).
  - Use: Active sidebar conversation row, `@` attached context file pills.
- **content-primary**: High-contrast reading copy and primary control labels (`NSColor.labelColor`).
  - Use: Markdown prose, prompt text, session titles, code source, primary button labels.
- **content-secondary**: Single-line metadata and supporting control foreground (`NSColor.secondaryLabelColor`).
  - Use: Tool activity summaries, workspace headers, agent subtitles, resting toolbar icons.
  - Avoid: Multi-line reading paragraphs (Light mode contrast is 3.95:1, below 4.5:1 body standard; use `content-primary`) or input placeholders (use `content-tertiary`).
- **content-tertiary**: Low-emphasis hints, placeholders, and disabled foreground (`NSColor.tertiaryLabelColor`).
  - Use: Empty composer placeholder, `⌘K` shortcut badge, disabled control icons.
  - Avoid: Readable status labels or elapsed durations — contrast is 1.88:1–2.26:1; use `content-secondary` instead.
- **content-on-accent**: High-contrast foreground over solid accent or primary action fills.
  - Use: Send and stop icon inside the solid composer action button.
- **border-subtle**: Hairline structural boundary (`NSColor.separatorColor`).
  - Use: `0.5pt` framed canvas edge and necessary section dividers.
- **border-elevated**: Adaptive rim outline for elevated cards and floating surfaces.
  - Use: Floating composer and permission approval card outer stroke.
  - Avoid: Recessed blocks or sidebar rows — creates nested borders; use borderless `surface-sunken` instead.
- **accent**: System-wide user accent color (`Color.accentColor`).
  - Use: Active primary submit button fill, focus rings, key interactive highlights.
- **status-warning**: User-decision amber signal (`NSColor.systemOrange`).
  - Use: `3pt` leading indicator bar on approval cards and sidebar waiting-approval icon.
  - Avoid: Body or label text on light surfaces — Light mode contrast is 2.31:1; tint only the indicator/icon and set text in `content-primary`.
- **status-danger**: Destructive or error signal (`NSColor.systemRed`).
  - Use: Destructive actions, failed write-backs, diff deletion counts (`−N`), and error badges.
- **status-success**: Completion and addition signal (`NSColor.systemGreen`).
  - Use: Diff addition counts (`+N`) and completed plan checklist markers.
  - Avoid: Body prose text — tint only compact indicators and numeric diff counts.
- **code-keyword**, **code-string**, **code-number**, **code-comment** distinguish syntax in the wide reader. Keep punctuation and other source text in **content-primary**.
- **diff-added-bg** / **diff-removed-bg**: Soft low-alpha green and red line washes for unified file diffs.
  - Use: Added (`+`) and removed (`−`) source lines inside recessed `surface-sunken` diff panels while keeping code text in `content-primary`.
- **agent-codex** / **agent-antigravity** / **agent-grok** / **agent-pi**: Calibrated low-saturation agent identity tints.
  - Use: `7pt` agent identity dots and `16pt` geometric CLI marks paired with visible agent names or VoiceOver labels.
- **folder-gray** / **folder-green** / **folder-blue** / **folder-purple** / **folder-yellow** / **folder-pink** / **folder-red** / **folder-orange**: Native macOS system accent tints (`NSColor.system*`).
  - Use: User-selectable project folder icon tints and right-click folder color picker swatches.
- **folder-bg-gray** .. **folder-bg-orange**: Soft translucent folder card background washes paired 1:1 with each folder tint.
  - Use: Expanded (and collapsed active) project folder group container background so the folder's chosen accent subtly tints its card well while preserving full legibility and contrast for inner white selection pills.

## Typography Roles (`DS.Typography`)

- **type-metric** (`24pt semibold`): Use for the main numeric total in a statistics summary, with monospaced digits.
- **type-title** (`15pt semibold`, tracking `-0.2pt`): Use for modal/sheet headers and empty-state titles.
- **type-body-reading** (`14pt regular`, line spacing `6pt`): Use for conversation prose, prompt blocks, and composer input.
  - Avoid: Sidebar rows, menus, or button labels — feels oversized on macOS desktop; use `type-control` instead.
- **type-control** (`13pt regular/medium/semibold`): Use for standard macOS sidebar rows, top bar titles, buttons, and menus.
- **type-code** (`12pt monospaced` SF Mono, line spacing `4pt`): Use for code blocks and expanded tool output/diffs.
- **type-caption** (`11pt regular/medium`, monospaced digits for metrics): Use for durations, workspace group headers, `⌘K` hints, and file chips.

## Shape, Spacing, Layout, Elevation & Motion

- **radius-xs** (`6pt`): Use for concentric inner pills inside `radius-sm` tracks (`8pt` outer − `2pt` inset = `6pt`).
- **radius-sm** (`8pt`): Use for icon buttons, sidebar rows, search field, segmented tracks, and inner composer controls.
- **radius-md** (`12pt`): Use for prompt blocks, code blocks, and approval cards.
- **radius-lg** (`14pt`): Use for the framed main conversation canvas.
- **radius-xl** (`16pt`): Use for floating context menu cards and modal glass headers.
- **radius-xxl** (`20pt`): Use for the sculpted floating `Composer` (`20pt` outer − `12pt` padding aligns concentrically with inner `32pt` circular/capsule controls).
- **radius-full** (`999pt`): Use for pills (`Capsule`) and circular action buttons (`Circle`).
- **space-xxs..space-xxxl** (`2, 4, 6, 8, 12, 16, 24, 32pt`): Use the 4pt macOS spacing grid for all stacks and paddings.
- **size** (`DS.Size`): `control-sm` (`28pt`), `control-md` (`32pt`), `row-sidebar` (`34pt`), `bar-top` (`44pt`), `window-min-width` (`480pt`), `window-min-height` (`460pt`), `compact-reading-threshold` (`560pt`), `sidebar-auto-collapse-width` (`680pt`), `sidebar-width` (`240pt`), `reading-max-width` (`720pt`), `conversation-bottom-buffer` (`140pt`), `traffic-light-inset` (`76pt`), `agent-dot` (`7pt`), `icon-sm/md/lg` (`11/14/16pt`), `editor-min/max-height` (`24/112pt`), `accent-bar-width` (`3pt`).
- **attachment-preview-width** (`96pt`), **attachment-preview-height** (`68pt`) define the thumbnail area in the composer.
- **trend-height** (`56pt`), **metric-column** (`56pt`), **usage-table-min-width** (`496pt`): Compact trend plot and aligned numeric columns in settings.
- **shadow-canvas** / **shadow-floating** (`DS.Shadow`): Use `shadow-canvas` on the framed main stage and `shadow-floating` on the floating composer and approval cards.
- **motion-press** (`0.20s, d=1.0`), **motion-disclosure** (`0.24s, d=1.0`), **motion-panel** (`0.34s, d=0.94`): Interruptible springs via `DS.Motion.resolved(_:reduceMotion:)`, degrading to a `150ms` cross-fade when Reduce Motion is enabled.

## Quota & Voice Notch Panels

The menu bar and camera housing share a dark surface from **notch-top** to **notch-bottom**. Use **type-quota-total** for the two Token totals, **quota-short** and **quota-week** for the 5-hour and weekly bars, **quota-cell** for square daily marks with **radius-cell** corners, and **motion-pendant** for the hanging ghost. The panel and pendant sizes exclude the curved shoulders. Keep header controls clear of the camera housing. Voice input reuses the same notch silhouette with **notch-primary-surface** / **notch-primary-ink** for primary dark-panel CTAs, **notch-keycap** / **notch-keycap-on-primary** for shortcut badges, and **voice-notch-width**, **voice-notch-min-height**, **voice-notch-max-height**, **voice-ghost**, **voice-rec-dot**, and **voice-transcript-max-height** for layout sizing.

## Screenshot Overlay & Translation Panels

Screen capture freezes all displays behind **capture-scrim** outside the active selection, framing the crop with **capture-selection-border** and rendering live pixel dimensions and the 8x loupe HUD on **capture-hud-bg** with **capture-hud-ink**. Floating annotation toolbars and DeepSeek Flash translation cards use `DS.Glass.floating` with **screenshot-toolbar-height**, **screenshot-loupe-size**, **screenshot-handle-size**, **screenshot-swatch-dot**, **translation-card-width**, and **translation-card-max-height**.

## Workspace Inspector

The docked multi-tab right workbench splits beside the conversation column, sizing the left conversation pane at **conversation-split-default-width** (with a floor of **conversation-split-min-width** and no artificial upper cap) while preserving at least **right-panel-min-width** for the right workbench (and **inspector-reading-min-width** when the right workbench is closed). At **four-column-min-width** the left session sidebar, conversation pane, active tab stage, and embedded workspace tree can coexist; below **embedded-tree-auto-collapse-width** (or whenever the right panel itself is dragged narrower than `right-panel-min-width + embedded-tree-min-width + resize-handle-width`) the embedded tree folds automatically, and below **right-panel-maximize-threshold** an open right workbench expands inline without floating scrims.

Size the split conversation header and right workbench tab bar with **workbench-tabbar-height** (reserving **collapsed-sidebar-title-inset**, or **fullscreen-collapsed-title-inset** in fullscreen, when the left sidebar is collapsed so controls clear the native window buttons and sidebar toggle) and secondary breadcrumb/mode bars with **workbench-subheader-height**, centering the browser-style new-tab launchpad within **launchpad-max-width** (stacking feature cards vertically below **launchpad-compact-threshold**) and sizing the collapsible file tree at **embedded-tree-width** (**embedded-tree-min-width** to **embedded-tree-max-width**). Frame semantic file badges with **file-icon-width**, use **right-sidebar-indicator** for quiet activity and Git status dots, **status-permission** for pending approvals, **workspace-preview-line-height** and **workspace-preview-gutter-width** for aligned source and diff rows, and **workspace-preview-find-width** for the inline source search field.

## Session Summary Popover

Model selection in the composer and settings shares a **model-popover-width** by **model-popover-height** panel. Keep search and provider filters above the scrolling results, with independent reasoning and speed controls on a fixed `surface-sunken` footer.

The top-right toolbar summary button anchors a compact popover sized with **summary-popover-width** and **summary-popover-max-height**, bounding active background process rows inside **summary-process-list-max-height**. Group workspace/Git status, session usage/context meters, and managed background processes on borderless `surface-sunken` cards without nested frames.

## Components

Reusable system components live exclusively in `app/Sources/DesignSystem/Components` (`IconButton`, `ActionButton`, `AgentBadge`, `SearchField`, `ContextPill`, `SettingRow`, `SidebarRow`). Every component in this folder pairs `<Name>.swift` with `<Name>.meta.swift` conforming to `ComponentMeta`.

