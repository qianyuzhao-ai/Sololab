// GENERATED FROM DESIGN.md BY scripts/ds-theme.swift — DO NOT EDIT.
import AppKit
import SwiftUI

enum DS {
    enum Color {
        private static func dynamic(light: @escaping @Sendable () -> NSColor, dark: @escaping @Sendable () -> NSColor) -> SwiftUI.Color {
            SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [.aqua, .darkAqua])
                return match == .darkAqua ? dark() : light()
            })
        }

        static let quotaShort = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.6275, green: 0.7490, blue: 0.9961, alpha: 1.0000))
        static let quotaWeek = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.4549, green: 0.8706, blue: 0.7882, alpha: 1.0000))
        static let quotaFade = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.3922, green: 0.5529, blue: 0.9922, alpha: 0.4000))
        static let notchTop = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0000, green: 0.0000, blue: 0.0000, alpha: 1.0000))
        static let notchTrack = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 0.1569))
        static let notchCell = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 0.0706))
        static let notchBottom = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.1059, green: 0.1216, blue: 0.1686, alpha: 1.0000))
        static let notchPrimarySurface = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000))
        static let notchPrimaryInk = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0667, green: 0.0745, blue: 0.0941, alpha: 1.0000))
        static let notchKeycap = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 0.1216))
        static let notchKeycapOnPrimary = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0000, green: 0.0000, blue: 0.0000, alpha: 0.0784))
        static let captureScrim = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0000, green: 0.0000, blue: 0.0000, alpha: 0.4510))
        static let captureSelectionBorder = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000))
        static let captureHudBg = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0667, green: 0.0745, blue: 0.0941, alpha: 0.8510))
        static let captureHudInk = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000))
        static let ghostInk = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.0353, green: 0.0431, blue: 0.0980, alpha: 1.0000))
        static let ghostEdge = dynamic(light: { NSColor(srgbRed: 0.2510, green: 0.3333, blue: 0.8706, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.3961, green: 0.4824, blue: 1.0000, alpha: 1.0000) })
        static let ghostHighlight = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000))
        static let ghostBase = SwiftUI.Color(nsColor: NSColor(srgbRed: 0.8745, green: 0.8941, blue: 0.9843, alpha: 1.0000))
        static let surfaceShell = dynamic(light: { NSColor.underPageBackgroundColor }, dark: { NSColor(srgbRed: 0.0784, green: 0.0784, blue: 0.0863, alpha: 1.0000) })
        static let surfaceCanvas = SwiftUI.Color(nsColor: NSColor.textBackgroundColor)
        static let surfaceSunken = SwiftUI.Color(nsColor: NSColor.tertiarySystemFill)
        static let surfaceRaised = dynamic(light: { NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.1569, green: 0.1569, blue: 0.1569, alpha: 1.0000) })
        static let surfaceHover = SwiftUI.Color(nsColor: NSColor.quaternarySystemFill)
        static let surfaceSelected = SwiftUI.Color(nsColor: NSColor.secondarySystemFill)
        static let contentPrimary = SwiftUI.Color(nsColor: NSColor.labelColor)
        static let contentSecondary = SwiftUI.Color(nsColor: NSColor.secondaryLabelColor)
        static let contentTertiary = SwiftUI.Color(nsColor: NSColor.tertiaryLabelColor)
        static let contentOnAccent = SwiftUI.Color(nsColor: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1.0000))
        static let borderSubtle = SwiftUI.Color(nsColor: NSColor.separatorColor)
        static let borderElevated = dynamic(light: { NSColor(srgbRed: 0.0000, green: 0.0000, blue: 0.0000, alpha: 0.0706) }, dark: { NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 0.1020) })
        static let accent = SwiftUI.Color.accentColor
        static let statusWarning = SwiftUI.Color(nsColor: NSColor.systemOrange)
        static let statusPermission = SwiftUI.Color(nsColor: NSColor.systemOrange)
        static let statusDanger = SwiftUI.Color(nsColor: NSColor.systemRed)
        static let statusSuccess = SwiftUI.Color(nsColor: NSColor.systemGreen)
        static let codeKeyword = dynamic(light: { NSColor(srgbRed: 0.3451, green: 0.3373, blue: 0.8392, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.4902, green: 0.4784, blue: 1.0000, alpha: 1.0000) })
        static let codeString = dynamic(light: { NSColor(srgbRed: 0.1373, green: 0.5020, blue: 0.4314, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.2039, green: 0.6588, blue: 0.5725, alpha: 1.0000) })
        static let codeNumber = dynamic(light: { NSColor(srgbRed: 0.7882, green: 0.3922, blue: 0.2588, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.8784, green: 0.4784, blue: 0.3412, alpha: 1.0000) })
        static let codeComment = SwiftUI.Color(nsColor: NSColor.secondaryLabelColor)
        static let diffAddedBg = dynamic(light: { NSColor(srgbRed: 0.1176, green: 0.6196, blue: 0.3529, alpha: 0.1020) }, dark: { NSColor(srgbRed: 0.1647, green: 0.7804, blue: 0.4392, alpha: 0.1333) })
        static let diffRemovedBg = dynamic(light: { NSColor(srgbRed: 0.8784, green: 0.2431, blue: 0.2431, alpha: 0.1020) }, dark: { NSColor(srgbRed: 1.0000, green: 0.3098, blue: 0.3098, alpha: 0.1333) })
        static let agentCodex = dynamic(light: { NSColor(srgbRed: 0.1373, green: 0.5020, blue: 0.4314, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.2039, green: 0.6588, blue: 0.5725, alpha: 1.0000) })
        static let agentAntigravity = dynamic(light: { NSColor(srgbRed: 0.7882, green: 0.3922, blue: 0.2588, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.8784, green: 0.4784, blue: 0.3412, alpha: 1.0000) })
        static let agentGrok = dynamic(light: { NSColor(srgbRed: 0.1176, green: 0.4157, blue: 0.8824, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.3020, green: 0.5608, blue: 0.9686, alpha: 1.0000) })
        static let agentPi = dynamic(light: { NSColor(srgbRed: 0.3451, green: 0.3373, blue: 0.8392, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.4902, green: 0.4784, blue: 1.0000, alpha: 1.0000) })
        static let folderGray = SwiftUI.Color(nsColor: NSColor.systemGray)
        static let folderGreen = SwiftUI.Color(nsColor: NSColor.systemGreen)
        static let folderBlue = SwiftUI.Color(nsColor: NSColor.systemBlue)
        static let folderPurple = SwiftUI.Color(nsColor: NSColor.systemIndigo)
        static let folderYellow = SwiftUI.Color(nsColor: NSColor.systemYellow)
        static let folderPink = dynamic(light: { NSColor(srgbRed: 0.8706, green: 0.4196, blue: 0.5412, alpha: 1.0000) }, dark: { NSColor(srgbRed: 0.9294, green: 0.4941, blue: 0.6118, alpha: 1.0000) })
        static let folderRed = SwiftUI.Color(nsColor: NSColor.systemRed)
        static let folderOrange = SwiftUI.Color(nsColor: NSColor.systemOrange)
        static let folderBgGray = SwiftUI.Color(nsColor: NSColor.tertiarySystemFill)
        static let folderBgGreen = dynamic(light: { NSColor(srgbRed: 0.1176, green: 0.6196, blue: 0.3529, alpha: 0.1176) }, dark: { NSColor(srgbRed: 0.1647, green: 0.7804, blue: 0.4392, alpha: 0.1490) })
        static let folderBgBlue = dynamic(light: { NSColor(srgbRed: 0.0392, green: 0.4784, blue: 1.0000, alpha: 0.1176) }, dark: { NSColor(srgbRed: 0.2000, green: 0.5843, blue: 1.0000, alpha: 0.1490) })
        static let folderBgPurple = dynamic(light: { NSColor(srgbRed: 0.3686, green: 0.3608, blue: 0.9020, alpha: 0.1176) }, dark: { NSColor(srgbRed: 0.4902, green: 0.4784, blue: 1.0000, alpha: 0.1490) })
        static let folderBgYellow = dynamic(light: { NSColor(srgbRed: 0.8510, green: 0.6078, blue: 0.0000, alpha: 0.1294) }, dark: { NSColor(srgbRed: 1.0000, green: 0.8392, blue: 0.0392, alpha: 0.1412) })
        static let folderBgPink = dynamic(light: { NSColor(srgbRed: 0.8706, green: 0.3569, blue: 0.5098, alpha: 0.1176) }, dark: { NSColor(srgbRed: 1.0000, green: 0.3922, blue: 0.5098, alpha: 0.1490) })
        static let folderBgRed = dynamic(light: { NSColor(srgbRed: 0.8784, green: 0.2431, blue: 0.2431, alpha: 0.1176) }, dark: { NSColor(srgbRed: 1.0000, green: 0.3098, blue: 0.3098, alpha: 0.1490) })
        static let folderBgOrange = dynamic(light: { NSColor(srgbRed: 0.8784, green: 0.4275, blue: 0.2118, alpha: 0.1412) }, dark: { NSColor(srgbRed: 1.0000, green: 0.5490, blue: 0.2588, alpha: 0.1490) })

        static func agent(_ agent: Agent) -> SwiftUI.Color {
            switch agent {
            case .codex: agentCodex
            case .agy: agentAntigravity
            case .grok: agentGrok
            case .pi: agentPi
            }
        }
        static var editorNSTextColor: NSColor { NSColor.labelColor }

        private static func srgbComponents(_ color: SwiftUI.Color, dark: Bool) -> (r: Double, g: Double, b: Double, a: Double) {
            let appName: NSAppearance.Name = dark ? .darkAqua : .aqua
            var result: (Double, Double, Double, Double) = (0, 0, 0, 1)
            NSAppearance(named: appName)?.performAsCurrentDrawingAppearance {
                if let s = NSColor(color).usingColorSpace(.sRGB) {
                    result = (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent), Double(s.alphaComponent))
                }
            }
            return result
        }

        static func resolvedHex(_ color: SwiftUI.Color, in scheme: ColorScheme) -> String {
            let c = srgbComponents(color, dark: scheme == .dark)
            let r = Int(round(c.r * 255)), g = Int(round(c.g * 255)), b = Int(round(c.b * 255))
            if c.a < 0.995 {
                return String(format: "#%02X%02X%02X @ %.0f%%", r, g, b, c.a * 100)
            }
            return String(format: "#%02X%02X%02X", r, g, b)
        }

        static func contrastRatio(foreground: SwiftUI.Color, over background: SwiftUI.Color, in scheme: ColorScheme) -> Double {
            let isDark = scheme == .dark
            let fg = srgbComponents(foreground, dark: isDark)
            let bg = srgbComponents(background, dark: isDark)
            let baseR = isDark ? 0.1176 : 1.0
            let bgR = bg.r * bg.a + baseR * (1 - bg.a)
            let bgG = bg.g * bg.a + baseR * (1 - bg.a)
            let bgB = bg.b * bg.a + baseR * (1 - bg.a)
            let fgR = fg.r * fg.a + bgR * (1 - fg.a)
            let fgG = fg.g * fg.a + bgG * (1 - fg.a)
            let fgB = fg.b * fg.a + bgB * (1 - fg.a)
            func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let l1 = 0.2126 * lin(fgR) + 0.7152 * lin(fgG) + 0.0722 * lin(fgB)
            let l2 = 0.2126 * lin(bgR) + 0.7152 * lin(bgG) + 0.0722 * lin(bgB)
            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }
    }

    enum Typography {
        static let quotaTotal = Font.system(size: 32, weight: .semibold)
        static let quotaTotalSize: CGFloat = 32
        static let quotaTotalLineSpacing: CGFloat = 2
        static let quota = Font.system(size: 17, weight: .semibold)
        static let quotaSize: CGFloat = 17
        static let quotaLineSpacing: CGFloat = 2
        static let metric = Font.system(size: 24, weight: .semibold)
        static let metricSize: CGFloat = 24
        static let metricLineSpacing: CGFloat = 2
        static let title = Font.system(size: 15, weight: .semibold)
        static let titleSize: CGFloat = 15
        static let titleLineSpacing: CGFloat = 2
        static let titleTracking: CGFloat = -0.2
        static let bodyReading = Font.system(size: 14, weight: .regular)
        static let bodyReadingSize: CGFloat = 14
        static let bodyReadingLineSpacing: CGFloat = 6
        static var editorNSFont: NSFont { NSFont.systemFont(ofSize: 14, weight: .regular) }
        static let control = Font.system(size: 13, weight: .regular)
        static let controlSize: CGFloat = 13
        static let controlLineSpacing: CGFloat = 2
        static let controlMedium = Font.system(size: 13, weight: .medium)
        static let controlSemibold = Font.system(size: 13, weight: .semibold)
        static let code = Font.system(size: 12, weight: .regular, design: .monospaced)
        static let codeSize: CGFloat = 12
        static let codeLineSpacing: CGFloat = 4
        static var codeNSFont: NSFont { NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) }
        static let caption = Font.system(size: 11, weight: .regular)
        static let captionSize: CGFloat = 11
        static let captionLineSpacing: CGFloat = 2
        static let captionMedium = Font.system(size: 11, weight: .medium)
    }

    enum Radius {
        static let cell: CGFloat = 2
        static let xs: CGFloat = 6
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 14
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 20
        static let full: CGFloat = 999
    }

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32

    }

    enum Size {
        static let controlSm: CGFloat = 28
        static let controlMd: CGFloat = 32
        static let rowSidebar: CGFloat = 34
        static let barTop: CGFloat = 44
        static let windowMinWidth: CGFloat = 480
        static let windowMinHeight: CGFloat = 460
        static let compactReadingThreshold: CGFloat = 560
        static let sidebarAutoCollapseWidth: CGFloat = 680
        static let sidebarWidth: CGFloat = 240
        static let sidebarMinWidth: CGFloat = 200
        static let sidebarMaxWidth: CGFloat = 360
        static let resizeHandleWidth: CGFloat = 6
        static let fourColumnMinWidth: CGFloat = 1440
        static let embeddedTreeAutoCollapseWidth: CGFloat = 960
        static let rightPanelMaximizeThreshold: CGFloat = 720
        static let conversationSplitDefaultWidth: CGFloat = 404
        static let conversationSplitMinWidth: CGFloat = 320
        static let conversationSplitMaxWidth: CGFloat = 580
        static let rightPanelMinWidth: CGFloat = 394
        static let embeddedTreeWidth: CGFloat = 248
        static let embeddedTreeMinWidth: CGFloat = 200
        static let embeddedTreeMaxWidth: CGFloat = 340
        static let workbenchTabbarHeight: CGFloat = 52
        static let workbenchSubheaderHeight: CGFloat = 38
        static let collapsedSidebarTitleInset: CGFloat = 136
        static let fullscreenCollapsedTitleInset: CGFloat = 56
        static let fileIconWidth: CGFloat = 20
        static let launchpadMaxWidth: CGFloat = 560
        static let inspectorReadingMinWidth: CGFloat = 520
        static let rightSidebarIndicator: CGFloat = 6
        static let workspacePreviewLineHeight: CGFloat = 20
        static let workspacePreviewGutterWidth: CGFloat = 56
        static let workspacePreviewFindWidth: CGFloat = 240
        static let readingMaxWidth: CGFloat = 720
        static let conversationBottomBuffer: CGFloat = 140
        static let trafficLightInset: CGFloat = 76
        static let agentDot: CGFloat = 7
        static let iconSm: CGFloat = 11
        static let iconMd: CGFloat = 14
        static let iconLg: CGFloat = 16
        static let editorMinHeight: CGFloat = 24
        static let editorMaxHeight: CGFloat = 112
        static let attachmentPreviewWidth: CGFloat = 96
        static let attachmentPreviewHeight: CGFloat = 68
        static let accentBarWidth: CGFloat = 3
        static let guideLineWidth: CGFloat = 2
        static let diffGutterWidth: CGFloat = 18
        static let toolDetailMaxHeight: CGFloat = 240
        static let swatchDot: CGFloat = 18
        static let swatchRing: CGFloat = 24
        static let menuWidth: CGFloat = 244
        static let launchArtWidth: CGFloat = 200
        static let launchArtHeight: CGFloat = 144
        static let trendHeight: CGFloat = 56
        static let metricColumn: CGFloat = 56
        static let usageTableMinWidth: CGFloat = 496
        static let quotaWidth: CGFloat = 748
        static let quotaHeight: CGFloat = 392
        static let quotaMeterHeight: CGFloat = 25
        static let quotaCell: CGFloat = 7.5
        static let quotaTrendHeight: CGFloat = 88
        static let quotaWideTrendHeight: CGFloat = 48
        static let pendantWidth: CGFloat = 204
        static let pendantHeight: CGFloat = 44
        static let pendantDrop: CGFloat = 40
        static let pendantGhost: CGFloat = 22
        static let voiceNotchWidth: CGFloat = 448
        static let voiceNotchMinHeight: CGFloat = 156
        static let voiceNotchMaxHeight: CGFloat = 216
        static let voiceGhost: CGFloat = 84
        static let voiceRecDot: CGFloat = 6
        static let voiceTranscriptMaxHeight: CGFloat = 68
        static let voiceVocabEditorHeight: CGFloat = 88
        static let screenshotToolbarHeight: CGFloat = 44
        static let screenshotLoupeSize: CGFloat = 112
        static let screenshotHandleSize: CGFloat = 8
        static let screenshotSwatchDot: CGFloat = 16
        static let translationCardWidth: CGFloat = 360
        static let translationCardMaxHeight: CGFloat = 320
        static let modelPopoverWidth: CGFloat = 384
        static let modelPopoverHeight: CGFloat = 448
        static let summaryPopoverWidth: CGFloat = 368
        static let summaryPopoverMaxHeight: CGFloat = 480
        static let summaryProcessListMaxHeight: CGFloat = 172
    }

    struct ShadowSpec: Sendable {
        let lightOpacity1: Double; let lightRadius1: CGFloat; let lightY1: CGFloat
        let lightOpacity2: Double; let lightRadius2: CGFloat; let lightY2: CGFloat
        let darkOpacity1: Double; let darkRadius1: CGFloat; let darkY1: CGFloat
    }

    enum Shadow {
        static let canvas = ShadowSpec(
            lightOpacity1: 0.06, lightRadius1: 4, lightY1: 1,
            lightOpacity2: 0.0, lightRadius2: 0, lightY2: 0,
            darkOpacity1: 0.24, darkRadius1: 6, darkY1: 2
        )
        static let popover = ShadowSpec(
            lightOpacity1: 0.08, lightRadius1: 3, lightY1: 1,
            lightOpacity2: 0.10, lightRadius2: 16, lightY2: 5,
            darkOpacity1: 0.36, darkRadius1: 16, darkY1: 6
        )
        static let floating = ShadowSpec(
            lightOpacity1: 0.08, lightRadius1: 2, lightY1: 1,
            lightOpacity2: 0.07, lightRadius2: 14, lightY2: 5,
            darkOpacity1: 0.36, darkRadius1: 16, darkY1: 6
        )
    }

    struct GlassSpec: Sendable {
        enum Variant: Sendable { case regular, clear }
        let variant: Variant
        let tint: SwiftUI.Color?
        let interactive: Bool
        let fallbackFill: SwiftUI.Color
        let fallbackBorder: SwiftUI.Color?

        var swiftUIGlass: SwiftUI.Glass {
            var base: SwiftUI.Glass = variant == .clear ? .clear : .regular
            if let tint {
                base = base.tint(tint)
            }
            if interactive {
                base = base.interactive()
            }
            return base
        }
    }

    enum Glass {
        static let floating = GlassSpec(
            variant: .regular,
            tint: nil,
            interactive: false,
            fallbackFill: DS.Color.surfaceRaised,
            fallbackBorder: DS.Color.borderElevated
        )
        static let control = GlassSpec(
            variant: .regular,
            tint: nil,
            interactive: true,
            fallbackFill: DS.Color.surfaceRaised,
            fallbackBorder: DS.Color.borderElevated
        )
        static let prominent = GlassSpec(
            variant: .regular,
            tint: DS.Color.accent,
            interactive: true,
            fallbackFill: DS.Color.accent,
            fallbackBorder: nil
        )
        static let destructive = GlassSpec(
            variant: .regular,
            tint: DS.Color.statusDanger,
            interactive: true,
            fallbackFill: DS.Color.statusDanger,
            fallbackBorder: nil
        )
        static let subtle = GlassSpec(
            variant: .clear,
            tint: nil,
            interactive: true,
            fallbackFill: DS.Color.surfaceHover,
            fallbackBorder: DS.Color.borderSubtle
        )
    }

    enum Motion {
        static let pendant = Animation.spring(response: 0.42, dampingFraction: 0.52)
        static let pendantResponse: Double = 0.42
        static let pendantDamping: Double = 0.52
        static let press = Animation.spring(response: 0.20, dampingFraction: 1.00)
        static let pressResponse: Double = 0.20
        static let pressDamping: Double = 1.00
        static let disclosure = Animation.spring(response: 0.24, dampingFraction: 1.00)
        static let disclosureResponse: Double = 0.24
        static let disclosureDamping: Double = 1.00
        static let panel = Animation.spring(response: 0.34, dampingFraction: 0.94)
        static let panelResponse: Double = 0.34
        static let panelDamping: Double = 0.94
        static let reducedFallback = Animation.easeOut(duration: 0.15)
        static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? reducedFallback : animation
        }
    }
}

private struct DSShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let spec: DS.ShadowSpec
    func body(content: Content) -> some View {
        if colorScheme == .dark {
            content.shadow(color: .black.opacity(spec.darkOpacity1), radius: spec.darkRadius1, y: spec.darkY1)
        } else {
            content
                .shadow(color: .black.opacity(spec.lightOpacity1), radius: spec.lightRadius1, y: spec.lightY1)
                .shadow(color: .black.opacity(spec.lightOpacity2), radius: spec.lightRadius2, y: spec.lightY2)
        }
    }
}

private struct DSGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let spec: DS.GlassSpec
    let shape: S
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(spec.fallbackFill, in: shape)
                .overlay {
                    if let border = spec.fallbackBorder {
                        shape.strokeBorder(border, lineWidth: 1)
                    }
                }
        } else {
            content
                .glassEffect(spec.swiftUIGlass, in: shape)
        }
    }
}

extension View {
    func dsShadow(_ spec: DS.ShadowSpec) -> some View {
        modifier(DSShadowModifier(spec: spec))
    }

    func dsGlass<S: InsettableShape>(_ spec: DS.GlassSpec, in shape: S) -> some View {
        modifier(DSGlassModifier(spec: spec, shape: shape))
    }

    func dsGlass(_ spec: DS.GlassSpec) -> some View {
        dsGlass(spec, in: Capsule(style: .continuous))
    }
}

// MARK: - Deprecated Aliases (Generated from DESIGN.md)
enum WorkbenchStyle {
    @available(*, deprecated, message: "Use DS.Size.sidebarWidth instead.")
    static let sidebarWidth: CGFloat = DS.Size.sidebarWidth
    @available(*, deprecated, message: "Use DS.Size.readingMaxWidth instead.")
    static let readingWidth: CGFloat = DS.Size.readingMaxWidth
    @available(*, deprecated, message: "Use DS.Motion.panel instead.")
    static let sidebarMotion = DS.Motion.panel
    @available(*, deprecated, message: "Use DS.Motion.disclosure instead.")
    static let detailMotion = DS.Motion.disclosure
    @available(*, deprecated, message: "Use DS.Color.surfaceCanvas instead.")
    static func canvas(_: ColorScheme) -> Color { DS.Color.surfaceCanvas }
    @available(*, deprecated, message: "Use DS.Color.surfaceShell instead.")
    static func shell(_: ColorScheme) -> Color { DS.Color.surfaceShell }
}

extension Agent {
    @available(*, deprecated, message: "Use DS.Color.agent(_:) instead.")
    var tint: Color { DS.Color.agent(self) }
    @available(*, deprecated, message: "Use AgentDot or DS.Color.agent(_:) instead.")
    var dot: some View { Circle().fill(DS.Color.agent(self)).frame(width: DS.Size.agentDot, height: DS.Size.agentDot) }
}
