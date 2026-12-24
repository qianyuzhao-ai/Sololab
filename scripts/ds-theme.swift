#!/usr/bin/env swift
import Foundation

// Generates app/Sources/DesignSystem/DesignTokens.generated.swift from DESIGN.md.
// Usage:
//   swift scripts/ds-theme.swift          # updates Swift tokens and docs/design-system.html
//   swift scripts/ds-theme.swift --check  # exits 1 if generated file is out of sync

enum ThemeGenError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self { case let .message(msg): return msg }
    }
}

struct ParsedFrontMatter {
    var colorPrimitives: [(key: String, value: String)] = []
    var colorRoles: [(name: String, props: [String: String])] = []
    var typographyRoles: [(name: String, props: [String: String])] = []
    var radiusRoles: [(name: String, value: String)] = []
    var spaceRoles: [(name: String, value: String)] = []
    var sizeRoles: [(name: String, value: String)] = []
    var shadowRoles: [(name: String, props: [String: String])] = []
    var glassRoles: [(name: String, props: [String: String])] = []
    var motionRoles: [(name: String, props: [String: String])] = []
    var deprecated: [(old: String, replacement: String)] = []
}

func extractFrontMatter(from markdown: String) throws -> [String] {
    let lines = markdown.components(separatedBy: .newlines)
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
        throw ThemeGenError.message("DESIGN.md is missing opening '---' YAML front matter.")
    }
    var result: [String] = []
    for line in lines.dropFirst() {
        if line.trimmingCharacters(in: .whitespaces) == "---" {
            return result
        }
        result.append(line)
    }
    throw ThemeGenError.message("DESIGN.md is missing closing '---' YAML front matter.")
}

func unquote(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespaces)
    if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
        s.removeFirst()
        s.removeLast()
    }
    return s
}

func parseKeyVal(_ trimmed: String) -> (String, String)? {
    guard let idx = trimmed.firstIndex(of: ":") else { return nil }
    let key = String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
    let val = unquote(String(trimmed[trimmed.index(after: idx)...]))
    return (key, val)
}

func parseFrontMatter(_ lines: [String]) -> ParsedFrontMatter {
    var out = ParsedFrontMatter()
    var l0 = ""
    var l1 = ""
    var l2 = ""

    func upsertProp(_ list: inout [(name: String, props: [String: String])], name: String, key: String, val: String) {
        if let i = list.firstIndex(where: { $0.name == name }) {
            list[i].props[key] = val
        } else {
            list.append((name: name, props: [key: val]))
        }
    }

    for raw in lines {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
        let indent = raw.prefix(while: { $0 == " " }).count
        guard let (k, v) = parseKeyVal(trimmed) else { continue }

        switch indent {
        case 0:
            l0 = k; l1 = ""; l2 = ""
        case 2:
            l1 = k; l2 = ""
            if l0 == "deprecated", !v.isEmpty {
                out.deprecated.append((old: k, replacement: v))
            }
        case 4:
            l2 = k
            if l0 == "primitives", l1 == "color", !v.isEmpty {
                out.colorPrimitives.append((key: k, value: v))
            } else if l0 == "roles", !v.isEmpty {
                switch l1 {
                case "radius": out.radiusRoles.append((name: k, value: v))
                case "space": out.spaceRoles.append((name: k, value: v))
                case "size": out.sizeRoles.append((name: k, value: v))
                default: break
                }
            }
        case 6:
            if l0 == "roles", !l2.isEmpty, !v.isEmpty {
                switch l1 {
                case "color": upsertProp(&out.colorRoles, name: l2, key: k, val: v)
                case "typography": upsertProp(&out.typographyRoles, name: l2, key: k, val: v)
                case "shadow": upsertProp(&out.shadowRoles, name: l2, key: k, val: v)
                case "glass": upsertProp(&out.glassRoles, name: l2, key: k, val: v)
                case "motion": upsertProp(&out.motionRoles, name: l2, key: k, val: v)
                default: break
                }
            }
        default:
            break
        }
    }
    return out
}

func camelCase(_ kebab: String, strippingPrefix prefix: String? = nil) -> String {
    var base = kebab
    if let p = prefix, base.hasPrefix(p) {
        base = String(base.dropFirst(p.count))
    }
    let parts = base.split(separator: "-").map(String.init)
    guard let first = parts.first else { return base }
    let rest = parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }
    return ([first] + rest).joined()
}

func primitiveNSColorExpr(_ spec: String) throws -> String {
    if spec.hasPrefix("nsColor:") {
        let name = String(spec.dropFirst("nsColor:".count))
        return "NSColor.\(name)"
    }
    if spec.hasPrefix("#") {
        let hex = String(spec.dropFirst())
        guard hex.count == 6 || hex.count == 8, let val = UInt64(hex, radix: 16) else {
            throw ThemeGenError.message("Invalid hex primitive '\(spec)'.")
        }
        let r, g, b, a: Double
        if hex.count == 6 {
            r = Double((val >> 16) & 0xFF) / 255.0
            g = Double((val >> 8) & 0xFF) / 255.0
            b = Double(val & 0xFF) / 255.0
            a = 1.0
        } else {
            r = Double((val >> 24) & 0xFF) / 255.0
            g = Double((val >> 16) & 0xFF) / 255.0
            b = Double((val >> 8) & 0xFF) / 255.0
            a = Double(val & 0xFF) / 255.0
        }
        return String(format: "NSColor(srgbRed: %.4f, green: %.4f, blue: %.4f, alpha: %.4f)", r, g, b, a)
    }
    throw ThemeGenError.message("Unsupported NSColor primitive '\(spec)'.")
}

func generateSwift(from fm: ParsedFrontMatter) throws -> String {
    let primMap = Dictionary(uniqueKeysWithValues: fm.colorPrimitives.map { ($0.key, $0.value) })
    var out: [String] = []
    out.append("// GENERATED FROM DESIGN.md BY scripts/ds-theme.swift — DO NOT EDIT.")
    out.append("import AppKit")
    out.append("import SwiftUI")
    out.append("")
    out.append("enum DS {")

    // 1. Colors
    out.append("    enum Color {")
    out.append("        private static func dynamic(light: @escaping @Sendable () -> NSColor, dark: @escaping @Sendable () -> NSColor) -> SwiftUI.Color {")
    out.append("            SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in")
    out.append("                let match = appearance.bestMatch(from: [.aqua, .darkAqua])")
    out.append("                return match == .darkAqua ? dark() : light()")
    out.append("            })")
    out.append("        }")
    out.append("")
    for role in fm.colorRoles {
        let ident = camelCase(role.name)
        guard let lightKey = role.props["light"], let darkKey = role.props["dark"],
              let lightSpec = primMap[lightKey], let darkSpec = primMap[darkKey] else {
            throw ThemeGenError.message("Color role '\(role.name)' references missing primitive.")
        }
        if lightSpec == darkSpec {
            if lightSpec.hasPrefix("swiftui:") {
                let name = String(lightSpec.dropFirst("swiftui:".count))
                out.append("        static let \(ident) = SwiftUI.Color.\(name)")
            } else {
                let expr = try primitiveNSColorExpr(lightSpec)
                out.append("        static let \(ident) = SwiftUI.Color(nsColor: \(expr))")
            }
        } else {
            let lExpr = try primitiveNSColorExpr(lightSpec)
            let dExpr = try primitiveNSColorExpr(darkSpec)
            out.append("        static let \(ident) = dynamic(light: { \(lExpr) }, dark: { \(dExpr) })")
        }
    }
    out.append("")
    out.append("        static func agent(_ agent: Agent) -> SwiftUI.Color {")
    out.append("            switch agent {")
    out.append("            case .codex: agentCodex")
    out.append("            case .agy: agentAntigravity")
    out.append("            case .grok: agentGrok")
    out.append("            case .pi: agentPi")
    out.append("            }")
    out.append("        }")
    out.append("        static var editorNSTextColor: NSColor { NSColor.labelColor }")
    out.append("")
    out.append("        private static func srgbComponents(_ color: SwiftUI.Color, dark: Bool) -> (r: Double, g: Double, b: Double, a: Double) {")
    out.append("            let appName: NSAppearance.Name = dark ? .darkAqua : .aqua")
    out.append("            var result: (Double, Double, Double, Double) = (0, 0, 0, 1)")
    out.append("            NSAppearance(named: appName)?.performAsCurrentDrawingAppearance {")
    out.append("                if let s = NSColor(color).usingColorSpace(.sRGB) {")
    out.append("                    result = (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent), Double(s.alphaComponent))")
    out.append("                }")
    out.append("            }")
    out.append("            return result")
    out.append("        }")
    out.append("")
    out.append("        static func resolvedHex(_ color: SwiftUI.Color, in scheme: ColorScheme) -> String {")
    out.append("            let c = srgbComponents(color, dark: scheme == .dark)")
    out.append("            let r = Int(round(c.r * 255)), g = Int(round(c.g * 255)), b = Int(round(c.b * 255))")
    out.append("            if c.a < 0.995 {")
    out.append("                return String(format: \"#%02X%02X%02X @ %.0f%%\", r, g, b, c.a * 100)")
    out.append("            }")
    out.append("            return String(format: \"#%02X%02X%02X\", r, g, b)")
    out.append("        }")
    out.append("")
    out.append("        static func contrastRatio(foreground: SwiftUI.Color, over background: SwiftUI.Color, in scheme: ColorScheme) -> Double {")
    out.append("            let isDark = scheme == .dark")
    out.append("            let fg = srgbComponents(foreground, dark: isDark)")
    out.append("            let bg = srgbComponents(background, dark: isDark)")
    out.append("            let baseR = isDark ? 0.1176 : 1.0")
    out.append("            let bgR = bg.r * bg.a + baseR * (1 - bg.a)")
    out.append("            let bgG = bg.g * bg.a + baseR * (1 - bg.a)")
    out.append("            let bgB = bg.b * bg.a + baseR * (1 - bg.a)")
    out.append("            let fgR = fg.r * fg.a + bgR * (1 - fg.a)")
    out.append("            let fgG = fg.g * fg.a + bgG * (1 - fg.a)")
    out.append("            let fgB = fg.b * fg.a + bgB * (1 - fg.a)")
    out.append("            func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }")
    out.append("            let l1 = 0.2126 * lin(fgR) + 0.7152 * lin(fgG) + 0.0722 * lin(fgB)")
    out.append("            let l2 = 0.2126 * lin(bgR) + 0.7152 * lin(bgG) + 0.0722 * lin(bgB)")
    out.append("            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)")
    out.append("        }")
    out.append("    }")
    out.append("")

    // 2. Typography
    out.append("    enum Typography {")
    for role in fm.typographyRoles {
        let ident = camelCase(role.name, strippingPrefix: "type-")
        let size = role.props["size"] ?? "13"
        let weight = role.props["weight"] ?? "regular"
        let design = role.props["design"] ?? "default"
        let lineSpacing = role.props["lineSpacing"] ?? "0"
        let tracking = role.props["tracking"] ?? "0"
        if design == "default" {
            out.append("        static let \(ident) = Font.system(size: \(size), weight: .\(weight))")
        } else {
            out.append("        static let \(ident) = Font.system(size: \(size), weight: .\(weight), design: .\(design))")
        }
        out.append("        static let \(ident)Size: CGFloat = \(size)")
        out.append("        static let \(ident)LineSpacing: CGFloat = \(lineSpacing)")
        if Double(tracking) != 0 {
            out.append("        static let \(ident)Tracking: CGFloat = \(tracking)")
        }
        if ident == "control" {
            out.append("        static let controlMedium = Font.system(size: \(size), weight: .medium)")
            out.append("        static let controlSemibold = Font.system(size: \(size), weight: .semibold)")
        }
        if ident == "caption" {
            out.append("        static let captionMedium = Font.system(size: \(size), weight: .medium)")
        }
        if ident == "bodyReading" {
            out.append("        static var editorNSFont: NSFont { NSFont.systemFont(ofSize: \(size), weight: .regular) }")
        }
        if ident == "code" {
            out.append("        static var codeNSFont: NSFont { NSFont.monospacedSystemFont(ofSize: \(size), weight: .regular) }")
        }
    }
    out.append("    }")
    out.append("")

    // 3. Radius
    out.append("    enum Radius {")
    for role in fm.radiusRoles {
        let ident = camelCase(role.name, strippingPrefix: "radius-")
        out.append("        static let \(ident): CGFloat = \(role.value)")
    }
    out.append("    }")
    out.append("")

    // 4. Space
    out.append("    enum Space {")
    for role in fm.spaceRoles {
        let ident = camelCase(role.name, strippingPrefix: "space-")
        out.append("        static let \(ident): CGFloat = \(role.value)")
    }
    out.append("")

    out.append("    }")
    out.append("")

    // 5. Size
    out.append("    enum Size {")
    for role in fm.sizeRoles {
        let ident = camelCase(role.name)
        out.append("        static let \(ident): CGFloat = \(role.value)")
    }
    out.append("    }")
    out.append("")

    // 6. Shadow
    out.append("    struct ShadowSpec: Sendable {")
    out.append("        let lightOpacity1: Double; let lightRadius1: CGFloat; let lightY1: CGFloat")
    out.append("        let lightOpacity2: Double; let lightRadius2: CGFloat; let lightY2: CGFloat")
    out.append("        let darkOpacity1: Double; let darkRadius1: CGFloat; let darkY1: CGFloat")
    out.append("    }")
    out.append("")
    out.append("    enum Shadow {")
    for role in fm.shadowRoles {
        let ident = camelCase(role.name, strippingPrefix: "shadow-")
        let p = role.props
        out.append("        static let \(ident) = ShadowSpec(")
        out.append("            lightOpacity1: \(p["lightOpacity1"] ?? "0"), lightRadius1: \(p["lightRadius1"] ?? "0"), lightY1: \(p["lightY1"] ?? "0"),")
        out.append("            lightOpacity2: \(p["lightOpacity2"] ?? "0"), lightRadius2: \(p["lightRadius2"] ?? "0"), lightY2: \(p["lightY2"] ?? "0"),")
        out.append("            darkOpacity1: \(p["darkOpacity1"] ?? "0"), darkRadius1: \(p["darkRadius1"] ?? "0"), darkY1: \(p["darkY1"] ?? "0")")
        out.append("        )")
    }
    out.append("    }")
    out.append("")

    // 7. Glass (macOS 27 Native Liquid Glass)
    out.append("    struct GlassSpec: Sendable {")
    out.append("        enum Variant: Sendable { case regular, clear }")
    out.append("        let variant: Variant")
    out.append("        let tint: SwiftUI.Color?")
    out.append("        let interactive: Bool")
    out.append("        let fallbackFill: SwiftUI.Color")
    out.append("        let fallbackBorder: SwiftUI.Color?")
    out.append("")
    out.append("        var swiftUIGlass: SwiftUI.Glass {")
    out.append("            var base: SwiftUI.Glass = variant == .clear ? .clear : .regular")
    out.append("            if let tint {")
    out.append("                base = base.tint(tint)")
    out.append("            }")
    out.append("            if interactive {")
    out.append("                base = base.interactive()")
    out.append("            }")
    out.append("            return base")
    out.append("        }")
    out.append("    }")
    out.append("")
    out.append("    enum Glass {")
    for role in fm.glassRoles {
        let ident = camelCase(role.name, strippingPrefix: "glass-")
        let p = role.props
        let variant = p["variant"] == "clear" ? ".clear" : ".regular"
        let interactive = p["interactive"] == "true" ? "true" : "false"
        let tintExpr: String
        let fallbackFill: String
        let fallbackBorder: String
        if let tintKey = p["tint"], !tintKey.isEmpty {
            let colorIdent = camelCase(tintKey)
            tintExpr = "DS.Color.\(colorIdent)"
            fallbackFill = "DS.Color.\(colorIdent)"
            fallbackBorder = "nil"
        } else if variant == ".clear" {
            tintExpr = "nil"
            fallbackFill = "DS.Color.surfaceHover"
            fallbackBorder = "DS.Color.borderSubtle"
        } else {
            tintExpr = "nil"
            fallbackFill = "DS.Color.surfaceRaised"
            fallbackBorder = "DS.Color.borderElevated"
        }
        out.append("        static let \(ident) = GlassSpec(")
        out.append("            variant: \(variant),")
        out.append("            tint: \(tintExpr),")
        out.append("            interactive: \(interactive),")
        out.append("            fallbackFill: \(fallbackFill),")
        out.append("            fallbackBorder: \(fallbackBorder)")
        out.append("        )")
    }
    out.append("    }")
    out.append("")

    // 8. Motion
    out.append("    enum Motion {")
    for role in fm.motionRoles {
        let ident = camelCase(role.name, strippingPrefix: "motion-")
        let response = role.props["response"] ?? "0.24"
        let damping = role.props["damping"] ?? "1.0"
        out.append("        static let \(ident) = Animation.spring(response: \(response), dampingFraction: \(damping))")
        out.append("        static let \(ident)Response: Double = \(response)")
        out.append("        static let \(ident)Damping: Double = \(damping)")
    }
    out.append("        static let reducedFallback = Animation.easeOut(duration: 0.15)")
    out.append("        static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {")
    out.append("            reduceMotion ? reducedFallback : animation")
    out.append("        }")
    out.append("    }")
    out.append("}")
    out.append("")

    // View helper for token shadows without raw .shadow() or scheme branches in components
    out.append("private struct DSShadowModifier: ViewModifier {")
    out.append("    @Environment(\\.colorScheme) private var colorScheme")
    out.append("    let spec: DS.ShadowSpec")
    out.append("    func body(content: Content) -> some View {")
    out.append("        if colorScheme == .dark {")
    out.append("            content.shadow(color: .black.opacity(spec.darkOpacity1), radius: spec.darkRadius1, y: spec.darkY1)")
    out.append("        } else {")
    out.append("            content")
    out.append("                .shadow(color: .black.opacity(spec.lightOpacity1), radius: spec.lightRadius1, y: spec.lightY1)")
    out.append("                .shadow(color: .black.opacity(spec.lightOpacity2), radius: spec.lightRadius2, y: spec.lightY2)")
    out.append("        }")
    out.append("    }")
    out.append("}")
    out.append("")
    out.append("private struct DSGlassModifier<S: InsettableShape>: ViewModifier {")
    out.append("    @Environment(\\.accessibilityReduceTransparency) private var reduceTransparency")
    out.append("    let spec: DS.GlassSpec")
    out.append("    let shape: S")
    out.append("    func body(content: Content) -> some View {")
    out.append("        if reduceTransparency {")
    out.append("            content")
    out.append("                .background(spec.fallbackFill, in: shape)")
    out.append("                .overlay {")
    out.append("                    if let border = spec.fallbackBorder {")
    out.append("                        shape.strokeBorder(border, lineWidth: 1)")
    out.append("                    }")
    out.append("                }")
    out.append("        } else {")
    out.append("            content")
    out.append("                .glassEffect(spec.swiftUIGlass, in: shape)")
    out.append("        }")
    out.append("    }")
    out.append("}")
    out.append("")
    out.append("extension View {")
    out.append("    func dsShadow(_ spec: DS.ShadowSpec) -> some View {")
    out.append("        modifier(DSShadowModifier(spec: spec))")
    out.append("    }")
    out.append("")
    out.append("    func dsGlass<S: InsettableShape>(_ spec: DS.GlassSpec, in shape: S) -> some View {")
    out.append("        modifier(DSGlassModifier(spec: spec, shape: shape))")
    out.append("    }")
    out.append("")
    out.append("    func dsGlass(_ spec: DS.GlassSpec) -> some View {")
    out.append("        dsGlass(spec, in: Capsule(style: .continuous))")
    out.append("    }")
    out.append("}")

    // Deprecated compatibility aliases generated from DESIGN.md deprecated section
    if !fm.deprecated.isEmpty {
        let depMap = Dictionary(uniqueKeysWithValues: fm.deprecated.map { ($0.old, $0.replacement) })
        out.append("")
        out.append("// MARK: - Deprecated Aliases (Generated from DESIGN.md)")
        out.append("enum WorkbenchStyle {")
        if let r = depMap["WorkbenchStyle.sidebarWidth"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static let sidebarWidth: CGFloat = \(r)")
        }
        if let r = depMap["WorkbenchStyle.readingWidth"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static let readingWidth: CGFloat = \(r)")
        }
        if let r = depMap["WorkbenchStyle.sidebarMotion"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static let sidebarMotion = \(r)")
        }
        if let r = depMap["WorkbenchStyle.detailMotion"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static let detailMotion = \(r)")
        }
        if let r = depMap["WorkbenchStyle.canvas"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static func canvas(_: ColorScheme) -> Color { \(r) }")
        }
        if let r = depMap["WorkbenchStyle.shell"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    static func shell(_: ColorScheme) -> Color { \(r) }")
        }
        out.append("}")
        out.append("")
        out.append("extension Agent {")
        if let r = depMap["Agent.tint"] {
            out.append("    @available(*, deprecated, message: \"Use \(r) instead.\")")
            out.append("    var tint: Color { DS.Color.agent(self) }")
        }
        if let r = depMap["Agent.dot"] {
            out.append("    @available(*, deprecated, message: \"Use AgentDot or \(r) instead.\")")
            out.append("    var dot: some View { Circle().fill(DS.Color.agent(self)).frame(width: DS.Size.agentDot, height: DS.Size.agentDot) }")
        }
        out.append("}")
    }

    out.append("")
    return out.joined(separator: "\n")
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let designMDURL = root.appendingPathComponent("DESIGN.md")
let outputURL = root.appendingPathComponent("app/Sources/DesignSystem/DesignTokens.generated.swift")

do {
    let md = try String(contentsOf: designMDURL, encoding: .utf8)
    let fmLines = try extractFrontMatter(from: md)
    let parsed = parseFrontMatter(fmLines)
    let generated = try generateSwift(from: parsed)

    // Keep the reference portable under file:// without fetching DESIGN.md at runtime.
    let pageURL = root.appendingPathComponent("docs/design-system.html")
    let page = try String(contentsOf: pageURL, encoding: .utf8)
    let marker = #"<script id="tokens" type="application/json">"#
    guard let start = page.range(of: marker)?.upperBound,
          let end = page.range(of: "</script>", range: start..<page.endIndex)?.lowerBound else {
        throw ThemeGenError.message("Missing token data block in docs/design-system.html")
    }
    func section<T>(_ name: String, _ pairs: [(String, T)]) throws -> String {
        let values = Dictionary(uniqueKeysWithValues: pairs)
        let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        return "  \"\(name)\": " + String(decoding: data, as: UTF8.self)
    }
    let lines = try [
        section("palette", parsed.colorPrimitives),
        section("color", parsed.colorRoles),
        section("typography", parsed.typographyRoles),
        section("radius", parsed.radiusRoles),
        section("space", parsed.spaceRoles),
        section("size", parsed.sizeRoles),
        section("shadow", parsed.shadowRoles),
        section("glass", parsed.glassRoles),
        section("motion", parsed.motionRoles),
    ]
    let updated = page.replacingCharacters(in: start..<end, with: "\n{\n" + lines.joined(separator: ",\n") + "\n}\n")

    if CommandLine.arguments.contains("--check") {
        guard updated == page else {
            throw ThemeGenError.message("docs/design-system.html is stale. Run swift scripts/ds-theme.swift")
        }
        let existing = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        if existing != generated {
            FileHandle.standardError.write(Data("app/Sources/DesignSystem/DesignTokens.generated.swift:1 theme-drift Generated theme differs from DESIGN.md. Run `swift scripts/ds-theme.swift`.\n".utf8))
            exit(1)
        }
        exit(0)
    }

    if updated != page { try updated.write(to: pageURL, atomically: true, encoding: .utf8) }
    try generated.write(to: outputURL, atomically: true, encoding: .utf8)
    print("Generated \(outputURL.path)")
} catch {
    FileHandle.standardError.write(Data("ds-theme error: \(error)\n".utf8))
    exit(1)
}
