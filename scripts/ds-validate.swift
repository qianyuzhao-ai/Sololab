#!/usr/bin/env swift
import Foundation

// Sololab Design System Validator
// Reads all tokens and deprecated aliases dynamically from DESIGN.md, and all component
// contracts/limits dynamically from <components.folder>/*.meta.swift.
//
// Modes:
//   swift scripts/ds-validate.swift               # validate codebase & prune ds-baseline.json
//   swift scripts/ds-validate.swift --ci          # strict CI check (fails on new OR stale baseline)
//   swift scripts/ds-validate.swift --hook        # PostToolUse hook (reads JSON stdin, exits 2 on new errors)
//   swift scripts/ds-validate.swift --write-baseline  # record current findings to ds-baseline.json

struct Finding: Hashable {
    let file: String
    let line: Int
    let rule: String
    let source: String
    let message: String
}

struct BaselineKey: Hashable, Comparable {
    let file: String
    let rule: String
    let source: String

    var serialized: String { "\(file)::\(rule)::\(source)" }

    static func < (lhs: BaselineKey, rhs: BaselineKey) -> Bool {
        lhs.serialized < rhs.serialized
    }
}

struct ParsedWhenNotToUse {
    let when: String
    let why: String
    let instead: String
}

struct ParsedMaxPerView {
    let prop: String
    let value: String
    let max: Int
}

struct ParsedComponentMeta {
    let component: String
    var whenNotToUse: [ParsedWhenNotToUse] = []
    var maxLabelChars: Int?
    var maxPerView: ParsedMaxPerView?
    var replaces: [String] = []
    var allowedModifiers: Set<String>?
    var example: String = ""
}

struct DesignSpec {
    var componentFolder = "app/Sources/DesignSystem/Components"
    var colorPrimitives: [String: String] = [:]
    var colorRoles: [(kebab: String, swift: String, lightPrim: String, darkPrim: String)] = []
    var validTokens: [String: Set<String>] = [:]
    var radiusValues: [String: String] = [:]   // "8" -> "DS.Radius.sm"
    var spaceValues: [String: String] = [:]    // "16" -> "DS.Space.xl"
    var deprecated: [(old: String, replacement: String)] = []
    var proseAvoid: [String: String] = [:]     // kebab role -> Avoid sentence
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

func unquote(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespaces)
    if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
        s.removeFirst()
        s.removeLast()
    }
    return s
}

func parseDesignMD(at url: URL) throws -> DesignSpec {
    let content = try String(contentsOf: url, encoding: .utf8)
    let lines = content.components(separatedBy: .newlines)
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
        throw NSError(domain: "DSValidate", code: 1, userInfo: [NSLocalizedDescriptionKey: "DESIGN.md missing YAML front matter."])
    }

    var fmLines: [String] = []
    var proseStart = 1
    for (idx, line) in lines.enumerated().dropFirst() {
        if line.trimmingCharacters(in: .whitespaces) == "---" {
            proseStart = idx + 1
            break
        }
        fmLines.append(line)
    }

    var spec = DesignSpec()
    spec.validTokens = [
        "Color": ["agent", "editorNSTextColor", "resolvedHex", "contrastRatio"],
        "Typography": ["controlMedium", "controlSemibold", "captionMedium", "editorNSFont", "codeNSFont"],
        "Radius": [],
        "Space": [],
        "Size": [],
        "Shadow": [],
        "Glass": [],
        "Motion": ["reducedFallback", "resolved"]
    ]

    var l0 = "", l1 = ""
    var tempColorRoles: [(name: String, light: String, dark: String)] = []
    var tempTypography: [(name: String, tracking: String)] = []

    for raw in fmLines {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
        let indent = raw.prefix(while: { $0 == " " }).count
        guard let colon = trimmed.firstIndex(of: ":") else { continue }
        let k = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
        let v = unquote(String(trimmed[trimmed.index(after: colon)...]))

        switch indent {
        case 0:
            l0 = k; l1 = ""
        case 2:
            l1 = k
            if l0 == "components", k == "folder", !v.isEmpty {
                spec.componentFolder = v
            } else if l0 == "deprecated", !v.isEmpty {
                spec.deprecated.append((old: k, replacement: v))
            }
        case 4:
            if l0 == "primitives", l1 == "color", !v.isEmpty {
                spec.colorPrimitives[k] = v
            } else if l0 == "roles" {
                switch l1 {
                case "color":
                    tempColorRoles.append((name: k, light: "", dark: ""))
                case "typography":
                    tempTypography.append((name: k, tracking: "0"))
                case "radius":
                    let ident = camelCase(k, strippingPrefix: "radius-")
                    spec.validTokens["Radius", default: []].insert(ident)
                    if !v.isEmpty { spec.radiusValues[v] = "DS.Radius.\(ident)" }
                case "space":
                    let ident = camelCase(k, strippingPrefix: "space-")
                    spec.validTokens["Space", default: []].insert(ident)
                    if !v.isEmpty { spec.spaceValues[v] = "DS.Space.\(ident)" }
                case "size":
                    let ident = camelCase(k)
                    spec.validTokens["Size", default: []].insert(ident)
                case "shadow":
                    let ident = camelCase(k, strippingPrefix: "shadow-")
                    spec.validTokens["Shadow", default: []].insert(ident)
                case "glass":
                    let ident = camelCase(k, strippingPrefix: "glass-")
                    spec.validTokens["Glass", default: []].insert(ident)
                case "motion":
                    let ident = camelCase(k, strippingPrefix: "motion-")
                    spec.validTokens["Motion", default: []].insert(ident)
                    spec.validTokens["Motion", default: []].insert("\(ident)Response")
                    spec.validTokens["Motion", default: []].insert("\(ident)Damping")
                default:
                    break
                }
            }
        case 6:
            if l0 == "roles", l1 == "color", !tempColorRoles.isEmpty {
                let lastIdx = tempColorRoles.count - 1
                if k == "light" { tempColorRoles[lastIdx].light = v }
                if k == "dark" { tempColorRoles[lastIdx].dark = v }
            } else if l0 == "roles", l1 == "typography", !tempTypography.isEmpty {
                let lastIdx = tempTypography.count - 1
                if k == "tracking" { tempTypography[lastIdx].tracking = v }
            }
        default:
            break
        }
    }

    for role in tempColorRoles {
        let ident = camelCase(role.name)
        spec.validTokens["Color", default: []].insert(ident)
        spec.colorRoles.append((kebab: role.name, swift: "DS.Color.\(ident)", lightPrim: role.light, darkPrim: role.dark))
    }

    for role in tempTypography {
        let ident = camelCase(role.name, strippingPrefix: "type-")
        spec.validTokens["Typography", default: []].insert(ident)
        spec.validTokens["Typography", default: []].insert("\(ident)Size")
        spec.validTokens["Typography", default: []].insert("\(ident)LineSpacing")
        if Double(role.tracking) != 0 {
            spec.validTokens["Typography", default: []].insert("\(ident)Tracking")
        }
    }

    // Parse prose Avoid lines
    var currentRole: String?
    for raw in lines.dropFirst(proseStart) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- **"), let endBold = trimmed.range(of: "**", range: trimmed.index(trimmed.startIndex, offsetBy: 4)..<trimmed.endIndex) {
            currentRole = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<endBold.lowerBound])
        } else if trimmed.hasPrefix("- Avoid:"), let role = currentRole {
            spec.proseAvoid[role] = String(trimmed.dropFirst("- Avoid:".count)).trimmingCharacters(in: .whitespaces)
        }
    }

    return spec
}

func regexMatches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [NSTextCheckingResult] {
    guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
    return re.matches(in: text, range: NSRange(text.startIndex..., in: text))
}

func substring(_ text: String, nsRange: NSRange) -> String {
    guard let r = Range(nsRange, in: text) else { return "" }
    return String(text[r])
}

func parseStringArrayLiteral(_ raw: String) -> [String] {
    regexMatches(#""([^"]+)""#, in: raw).map { substring(raw, nsRange: $0.range(at: 1)) }
}

func parseComponentMetas(in folderURL: URL) throws -> [String: ParsedComponentMeta] {
    guard FileManager.default.fileExists(atPath: folderURL.path) else { return [:] }
    let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasSuffix(".meta.swift") }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var result: [String: ParsedComponentMeta] = [:]
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        guard let compMatch = regexMatches(#"component:\s*"([^"]+)""#, in: text).first else { continue }
        let name = substring(text, nsRange: compMatch.range(at: 1))
        var meta = ParsedComponentMeta(component: name)

        for m in regexMatches(#"WhenNotToUse\(\s*when:\s*"([^"]+)",\s*why:\s*"([^"]+)",\s*instead:\s*"([^"]+)"\s*\)"#, in: text, options: [.dotMatchesLineSeparators]) {
            meta.whenNotToUse.append(
                ParsedWhenNotToUse(
                    when: substring(text, nsRange: m.range(at: 1)),
                    why: substring(text, nsRange: m.range(at: 2)),
                    instead: substring(text, nsRange: m.range(at: 3))
                )
            )
        }

        if let maxChars = regexMatches(#"maxLabelChars:\s*(\d+)"#, in: text).first {
            meta.maxLabelChars = Int(substring(text, nsRange: maxChars.range(at: 1)))
        }
        if let mpv = regexMatches(#"MaxPerViewLimit\(\s*prop:\s*"([^"]+)",\s*value:\s*"([^"]+)",\s*max:\s*(\d+)\s*\)"#, in: text).first {
            meta.maxPerView = ParsedMaxPerView(
                prop: substring(text, nsRange: mpv.range(at: 1)),
                value: substring(text, nsRange: mpv.range(at: 2)),
                max: Int(substring(text, nsRange: mpv.range(at: 3))) ?? 1
            )
        }
        if let rep = regexMatches(#"replaces:\s*\[([^\]]*)\]"#, in: text, options: [.dotMatchesLineSeparators]).first {
            meta.replaces = parseStringArrayLiteral(substring(text, nsRange: rep.range(at: 1)))
        }
        if let mods = regexMatches(#"allowedModifiers:\s*\[([^\]]*)\]"#, in: text, options: [.dotMatchesLineSeparators]).first {
            meta.allowedModifiers = Set(parseStringArrayLiteral(substring(text, nsRange: mods.range(at: 1))))
        }
        if let ex = regexMatches(##"example:\s*#?"([^\n]+)"#?"##, in: text).first {
            meta.example = substring(text, nsRange: ex.range(at: 1))
        }

        result[name] = meta
    }
    return result
}

// Strip line comments and replace string contents with spaces (preserving line breaks & offsets)
func sanitizeSwiftLine(_ line: String) -> String {
    var chars = Array(line)
    var i = 0
    var inString = false
    while i < chars.count {
        if !inString && i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "/" {
            for j in i..<chars.count { chars[j] = " " }
            break
        }
        if chars[i] == "\"" {
            let escaped = i > 0 && chars[i - 1] == "\\"
            if !escaped {
                inString.toggle()
                i += 1
                continue
            }
        }
        if inString {
            chars[i] = " "
        }
        i += 1
    }
    return String(chars)
}

func lineNumber(at utf16Offset: Int, in lineStarts: [Int]) -> Int {
    var low = 0, high = lineStarts.count - 1
    while low <= high {
        let mid = (low + high) / 2
        if lineStarts[mid] <= utf16Offset {
            low = mid + 1
        } else {
            high = mid - 1
        }
    }
    return max(1, high + 1)
}

func computeLineStarts(_ text: String) -> [Int] {
    var starts = [0]
    var offset = 0
    for ch in text {
        offset += ch.utf16.count
        if ch == "\n" { starts.append(offset) }
    }
    return starts
}

func parseHexRGB(_ hexSpec: String) -> (Double, Double, Double)? {
    var h = hexSpec.trimmingCharacters(in: .whitespaces)
    if h.hasPrefix("#") { h.removeFirst() }
    guard h.count == 6, let val = UInt64(h, radix: 16) else { return nil }
    return (
        Double((val >> 16) & 0xFF) / 255.0,
        Double((val >> 8) & 0xFF) / 255.0,
        Double(val & 0xFF) / 255.0
    )
}

func suggestColorRole(for rawToken: String, spec: DesignSpec) -> String {
    let lower = rawToken.lowercased()
    if lower.contains("orange") {
        let avoid = spec.proseAvoid["status-warning"].map { " Note: \($0)" } ?? ""
        return "Matches DS.Color.statusWarning: use DS.Color.statusWarning.\(avoid)"
    }
    if lower == ".red" || lower.contains("systemred") {
        return "Matches DS.Color.statusDanger: use DS.Color.statusDanger."
    }
    if lower.contains(".secondary") {
        return "Multiple roles match (.secondary): choose by job — DS.Color.contentSecondary (single-line metadata/controls) or DS.Color.contentTertiary (placeholders/hints)."
    }
    if lower.contains(".tertiary") {
        return "Matches DS.Color.contentTertiary: use DS.Color.contentTertiary."
    }
    if let opMatch = regexMatches(#"opacity\(\s*(0\.\d+)\s*\)"#, in: lower).first,
       let alpha = Double(substring(lower, nsRange: opMatch.range(at: 1))) {
        if alpha <= 0.055 {
            return "Multiple roles match opacity \(alpha): choose by job — DS.Color.surfaceSunken (recessed blocks/search) or DS.Color.surfaceHover (pointer hover)."
        } else if alpha <= 0.12 {
            return "Multiple roles match opacity \(alpha): choose by job — DS.Color.surfaceSelected (active row/pill) or DS.Color.borderSubtle / DS.Color.borderElevated (strokes)."
        }
    }
    if let hexMatch = regexMatches(#"#[0-9a-fA-F]{6}"#, in: rawToken).first,
       let (r, g, b) = parseHexRGB(substring(rawToken, nsRange: hexMatch.range)) {
        var matches: [String] = []
        for role in spec.colorRoles {
            for primKey in [role.lightPrim, role.darkPrim] {
                if let pSpec = spec.colorPrimitives[primKey], let (pr, pg, pb) = parseHexRGB(pSpec) {
                    if abs(r - pr) <= 0.03 && abs(g - pg) <= 0.03 && abs(b - pb) <= 0.03, !matches.contains(role.swift) {
                        matches.append(role.swift)
                    }
                }
            }
        }
        if matches.count == 1 {
            return "Matches \(matches[0]): use \(matches[0])."
        } else if matches.count > 1 {
            return "Multiple roles match this color (\(matches.joined(separator: ", "))): choose by job in DESIGN.md."
        }
    }
    let allRoles = spec.colorRoles.map(\.swift).joined(separator: ", ")
    return "Choose a semantic role by job from DESIGN.md (\(allRoles))."
}

// Balanced scan for component calls and their chained view modifiers
func checkComponentCalls(
    in rawText: String,
    sanitizedLines: [String],
    rawLines: [String],
    file: String,
    metas: [String: ParsedComponentMeta],
    isComponentDir: Bool
) -> [Finding] {
    guard !isComponentDir else { return [] }
    var findings: [Finding] = []
    let sanitizedFull = sanitizedLines.joined(separator: "\n")
    let lineStarts = computeLineStarts(rawText)
    let chars = Array(sanitizedFull)
    let rawChars = Array(rawText)

    for (compName, meta) in metas.sorted(by: { $0.key < $1.key }) {
        let matches = regexMatches("\\b\(NSRegularExpression.escapedPattern(for: compName))\\s*\\(", in: sanitizedFull)
        var totalInstances = 0
        var matchingPropInstances = 0
        var propExceedLines: [(line: Int, src: String)] = []
        var totalExceedLines: [(line: Int, src: String)] = []

        for m in matches {
            guard let swiftRange = Range(m.range, in: sanitizedFull) else { continue }
            let startCharIdx = sanitizedFull.distance(from: sanitizedFull.startIndex, to: swiftRange.lowerBound)
            let openParenIdx = sanitizedFull.distance(from: sanitizedFull.startIndex, to: swiftRange.upperBound) - 1

            // Skip declarations like `struct ActionButton`
            let prefixStart = max(0, startCharIdx - 12)
            let prefixStr = String(chars[prefixStart..<startCharIdx])
            if prefixStr.contains("struct ") || prefixStr.contains("extension ") { continue }

            let callLine = lineNumber(at: m.range.location, in: lineStarts)
            let callLineSrc = rawLines[min(rawLines.count - 1, callLine - 1)].trimmingCharacters(in: .whitespaces)

            // Find matching closing ')'
            var depth = 0
            var i = openParenIdx
            while i < chars.count {
                if chars[i] == "(" { depth += 1 }
                else if chars[i] == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                i += 1
            }
            guard i < chars.count else { continue }
            let argsRaw = String(rawChars[(openParenIdx + 1)..<i])

            // 1. Check maxLabelChars on literal first string argument
            if let maxChars = meta.maxLabelChars {
                let trimmedArgs = argsRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedArgs.hasPrefix("\""),
                   let firstStr = regexMatches(#"^"([^"\\]*(?:\\.[^"\\]*)*)""#, in: trimmedArgs).first {
                    let literal = substring(trimmedArgs, nsRange: firstStr.range(at: 1))
                    if !literal.contains("\\(") && literal.count > maxChars {
                        findings.append(Finding(
                            file: file,
                            line: callLine,
                            rule: "max-label-chars",
                            source: callLineSrc,
                            message: "\(compName) label \"\(literal)\" is \(literal.count) characters (limit: \(maxChars) in \(compName).meta.swift). Shorten the label to \(maxChars) characters or fewer."
                        ))
                    }
                }
            }

            // 2. Count maxPerView
            totalInstances += 1
            totalExceedLines.append((callLine, callLineSrc))
            if let mpv = meta.maxPerView, mpv.prop != "*" {
                let propPattern = "\\b\(NSRegularExpression.escapedPattern(for: mpv.prop))\\s*:\\s*\(NSRegularExpression.escapedPattern(for: mpv.value))\\b"
                if !regexMatches(propPattern, in: argsRaw).isEmpty {
                    matchingPropInstances += 1
                    propExceedLines.append((callLine, callLineSrc))
                }
            }

            // Advance past any trailing closures `{ ... }` (and labeled trailing closures `accessory: { ... }`)
            var cursor = i + 1
            while cursor < chars.count {
                while cursor < chars.count && (chars[cursor].isWhitespace || chars[cursor].isNewline) { cursor += 1 }
                if cursor < chars.count && chars[cursor] == "{" {
                    var bDepth = 0
                    while cursor < chars.count {
                        if chars[cursor] == "{" { bDepth += 1 }
                        else if chars[cursor] == "}" {
                            bDepth -= 1
                            if bDepth == 0 { cursor += 1; break }
                        }
                        cursor += 1
                    }
                } else {
                    // Check for labeled trailing closure like `onRemove: {`
                    var probe = cursor
                    while probe < chars.count && (chars[probe].isLetter || chars[probe].isNumber || chars[probe] == "_") { probe += 1 }
                    if probe > cursor && probe < chars.count && chars[probe] == ":" {
                        probe += 1
                        while probe < chars.count && chars[probe].isWhitespace { probe += 1 }
                        if probe < chars.count && chars[probe] == "{" {
                            cursor = probe
                            continue
                        }
                    }
                    break
                }
            }

            // 3. Inspect chained `.modifierName(...)` or `.modifierName { ... }`
            if let allowed = meta.allowedModifiers {
                while cursor < chars.count {
                    while cursor < chars.count && (chars[cursor].isWhitespace || chars[cursor].isNewline) { cursor += 1 }
                    guard cursor < chars.count && chars[cursor] == "." else { break }
                    let dotIdx = cursor
                    cursor += 1
                    let nameStart = cursor
                    while cursor < chars.count && (chars[cursor].isLetter || chars[cursor].isNumber || chars[cursor] == "_") {
                        cursor += 1
                    }
                    guard cursor > nameStart else { break }
                    let modName = String(chars[nameStart..<cursor])

                    // Compute UTF-16 offset for accurate line number
                    let prefixString = String(rawChars[0..<min(rawChars.count, dotIdx)])
                    let modLine = lineNumber(at: prefixString.utf16.count, in: lineStarts)
                    let modSrc = rawLines[min(rawLines.count - 1, modLine - 1)].trimmingCharacters(in: .whitespaces)

                    if !allowed.contains(modName) {
                        let fix: String
                        switch modName {
                        case "padding":
                            fix = "Move outer spacing to a parent HStack/VStack(spacing: DS.Space.*) or wrapper container instead of .padding(...) on \(compName)."
                        case "frame":
                            fix = compName == "ActionButton"
                                ? "Use \(compName)(..., size: .compact | .regular) instead of overriding Apple HIG height/width with .frame(...)."
                                : "Do not override \(compName)'s intrinsic Apple HIG size with .frame(...); wrap in a parent layout container for positioning."
                        case "background", "foregroundStyle", "foregroundColor", "tint", "overlay", "border", "opacity":
                            fix = compName == "ActionButton"
                                ? "Use \(compName)(..., variant: .primary | .secondary | .destructive) instead of .\(modName)(...). See DESIGN.md and \(compName).meta.swift."
                                : "Do not restyle \(compName) with .\(modName)(...); see DESIGN.md and \(compName).meta.swift."
                        case "font", "fontWeight":
                            fix = "Do not override \(compName)'s typography with .\(modName)(...); \(compName) uses approved DS.Typography roles internally."
                        default:
                            fix = "Allowed modifiers on \(compName): \(allowed.sorted().joined(separator: ", ")). See DESIGN.md and \(compName).meta.swift."
                        }
                        findings.append(Finding(
                            file: file,
                            line: modLine,
                            rule: "no-restyle",
                            source: modSrc,
                            message: ".\(modName)(...) is not allowed on reusable component \(compName). \(fix)"
                        ))
                    }

                    // Advance past modifier's `( ... )` and optional trailing `{ ... }`
                    while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }
                    if cursor < chars.count && chars[cursor] == "(" {
                        var pDepth = 0
                        while cursor < chars.count {
                            if chars[cursor] == "(" { pDepth += 1 }
                            else if chars[cursor] == ")" {
                                pDepth -= 1
                                if pDepth == 0 { cursor += 1; break }
                            }
                            cursor += 1
                        }
                    }
                    while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }
                    if cursor < chars.count && chars[cursor] == "{" {
                        var bDepth = 0
                        while cursor < chars.count {
                            if chars[cursor] == "{" { bDepth += 1 }
                            else if chars[cursor] == "}" {
                                bDepth -= 1
                                if bDepth == 0 { cursor += 1; break }
                            }
                            cursor += 1
                        }
                    }
                }
            }
        }

        // Emit maxPerView findings if exceeded
        if let mpv = meta.maxPerView {
            if mpv.prop == "*", totalInstances > mpv.max {
                for excess in totalExceedLines.dropFirst(mpv.max) {
                    findings.append(Finding(
                        file: file,
                        line: excess.line,
                        rule: "max-per-view",
                        source: excess.src,
                        message: "Found \(totalInstances) \(compName) instances in \(file) (max: \(mpv.max) in \(compName).meta.swift). Keep at most \(mpv.max) \(compName) per view."
                    ))
                }
            } else if mpv.prop != "*", matchingPropInstances > mpv.max {
                for excess in propExceedLines.dropFirst(mpv.max) {
                    findings.append(Finding(
                        file: file,
                        line: excess.line,
                        rule: "max-per-view",
                        source: excess.src,
                        message: "Found \(matchingPropInstances) \(compName) calls with \(mpv.prop): \(mpv.value) in \(file) (max: \(mpv.max) in \(compName).meta.swift). Keep one primary action and use variant: .secondary for others."
                    ))
                }
            }
        }
    }

    return findings
}

func validateFile(
    relativePath: String,
    rootURL: URL,
    spec: DesignSpec,
    metas: [String: ParsedComponentMeta]
) throws -> [Finding] {
    let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
    guard normalized.hasPrefix("app/Sources/"), normalized.hasSuffix(".swift") else { return [] }
    if normalized == "app/Sources/DesignSystem/DesignTokens.generated.swift" { return [] }
    if normalized == "app/Sources/DesignSystem/ComponentMeta.swift" { return [] }
    if normalized.hasSuffix(".meta.swift") { return [] }
    if normalized.hasPrefix("app/Sources/Store/") || normalized.hasPrefix("app/Sources/EngineBridge/") { return [] }

    let isComponentDir = normalized.hasPrefix(spec.componentFolder.hasSuffix("/") ? spec.componentFolder : spec.componentFolder + "/")
    let fileURL = rootURL.appendingPathComponent(normalized)
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }

    let rawText = try String(contentsOf: fileURL, encoding: .utf8)
    let rawLines = rawText.components(separatedBy: .newlines)
    let sanitizedLines = rawLines.map(sanitizeSwiftLine)
    var findings: [Finding] = []

    // Build replacement map from component metadata `replaces`
    var replacementMap: [String: ParsedComponentMeta] = [:]
    for (_, m) in metas {
        for r in m.replaces { replacementMap[r] = m }
    }

    for (idx, clean) in sanitizedLines.enumerated() {
        let lineNo = idx + 1
        let rawLine = rawLines[idx]
        let src = rawLine.trimmingCharacters(in: .whitespaces)
        if clean.trimmingCharacters(in: .whitespaces).isEmpty { continue }

        // 1. Unknown DS.* tokens
        for m in regexMatches(#"\bDS\.([A-Za-z]+)\.([A-Za-z0-9_]+)\b"#, in: clean) {
            let group = substring(clean, nsRange: m.range(at: 1))
            let member = substring(clean, nsRange: m.range(at: 2))
            if let validMembers = spec.validTokens[group] {
                if !validMembers.contains(member) {
                    let choices = validMembers.sorted().map { "DS.\(group).\($0)" }.joined(separator: ", ")
                    findings.append(Finding(
                        file: normalized, line: lineNo, rule: "unknown-token", source: src,
                        message: "Unknown token DS.\(group).\(member) is not in DESIGN.md. Valid DS.\(group) tokens: \(choices)."
                    ))
                }
            } else {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "unknown-token", source: src,
                    message: "Unknown token namespace DS.\(group) is not in DESIGN.md. Valid namespaces: \(spec.validTokens.keys.sorted().map { "DS.\($0)" }.joined(separator: ", "))."
                ))
            }
        }

        // 2. Deprecated tokens from DESIGN.md
        for dep in spec.deprecated {
            if dep.old.hasPrefix("Agent.") {
                let member = String(dep.old.dropFirst("Agent.".count))
                if !regexMatches("\\.\(NSRegularExpression.escapedPattern(for: member))\\b(?!\\s*\\()", in: clean).isEmpty {
                    let compHint = replacementMap[dep.old].map { " Prefer \($0.component) (e.g. `\($0.example)`)." } ?? ""
                    findings.append(Finding(
                        file: normalized, line: lineNo, rule: "deprecated-token", source: src,
                        message: "Deprecated token '\(dep.old)' from DESIGN.md. Use \(dep.replacement) instead.\(compHint)"
                    ))
                }
            } else if clean.contains(dep.old) {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "deprecated-token", source: src,
                    message: "Deprecated token '\(dep.old)' from DESIGN.md. Use \(dep.replacement) instead."
                ))
            }
        }

        // 3. Raw colors
        let rawColorPatterns = [
            #"\b(?:SwiftUI\.)?Color\s*\(\s*(?:red|white|hue|nsColor|sRGB|cgColor)\s*:"#,
            #"\bNSColor\s*\."#,
            #"\bNSColor\s*\("#,
            #"#[0-9A-Fa-f]{6,8}\b"#,
            #"\.(?:primary|secondary)\s*\.\s*opacity\s*\(\s*0\.\d+\s*\)"#,
            #"foregroundStyle\s*\(\s*\.(?:secondary|tertiary)\s*\)"#,
            #"foregroundColor\s*\("#,
            #"(?:foregroundStyle|fill|background|stroke|strokeBorder|tint)\s*\(\s*\.(?:orange|red|blue|indigo|green|yellow|purple|pink|mint|teal|cyan|brown|gray|black|white)\b"#,
            #"\?\s*\.(?:black|white)\s*:\s*\.(?:black|white)"#
        ]
        for pat in rawColorPatterns {
            // Check hex on rawLine only inside Color(...) so docs/urls aren't misread
            let targetLine = pat.hasPrefix("#") ? (clean.contains("Color") ? rawLine : "") : clean
            if let m = regexMatches(pat, in: targetLine).first {
                let token = substring(targetLine, nsRange: m.range)
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "no-raw-color", source: src,
                    message: "Raw color '\(token.trimmingCharacters(in: .whitespaces))' in UI code. \(suggestColorRole(for: src, spec: spec))"
                ))
                break
            }
        }

        // 4. Dark-mode view overrides
        if !regexMatches(#"(?:scheme|colorScheme|currentAppearance)\s*==\s*\.dark"#, in: clean).isEmpty {
            findings.append(Finding(
                file: normalized, line: lineNo, rule: "no-dark-override", source: src,
                message: "Do not branch on `.dark` in UI views. Dark mode swaps inside DESIGN.md roles (use DS.Color.* and .dsShadow(DS.Shadow.*))."
            ))
        }

        // 5. Raw fonts
        let rawFontPatterns = [
            #"\.font\s*\(\s*\.system\s*\("#,
            #"\bNSFont\.systemFont\s*\("#,
            #"\.font\s*\(\s*\.(?:caption|caption2|footnote|subheadline|callout|body|headline|title|title2|title3|largeTitle)\b"#
        ]
        for pat in rawFontPatterns {
            if !regexMatches(pat, in: clean).isEmpty {
                let validFonts = (spec.validTokens["Typography"] ?? []).filter { !$0.hasSuffix("LineSpacing") && !$0.hasSuffix("Tracking") }.sorted().map { "DS.Typography.\($0)" }.joined(separator: ", ")
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "no-raw-font", source: src,
                    message: "Raw font specification in UI code. Use an approved typography role from DESIGN.md (\(validFonts))."
                ))
                break
            }
        }

        // 6. Raw corner radius
        if let m = regexMatches(#"cornerRadius\s*[:\(]\s*(\d+(?:\.\d+)?)"#, in: clean).first {
            let val = substring(clean, nsRange: m.range(at: 1))
            let suggestion = spec.radiusValues[val].map { "Matches \($0): use \($0)." }
                ?? "Use an approved radius role from DESIGN.md (\(spec.radiusValues.values.sorted().joined(separator: ", ")))."
            findings.append(Finding(
                file: normalized, line: lineNo, rule: "no-raw-radius", source: src,
                message: "Raw corner radius '\(val)' in UI code. \(suggestion)"
            ))
        }

        // 7. Raw shadow
        if !regexMatches(#"\.shadow\s*\("#, in: clean).isEmpty {
            let shadows = (spec.validTokens["Shadow"] ?? []).sorted().map { ".dsShadow(DS.Shadow.\($0))" }.joined(separator: " or ")
            findings.append(Finding(
                file: normalized, line: lineNo, rule: "no-raw-shadow", source: src,
                message: "Raw .shadow(...) modifier in UI code. Use \(shadows) from DESIGN.md."
            ))
        }

        // 8. Arbitrary spacing / padding numbers (0 is allowed)
        let spacePatterns = [
            #"\.padding\s*\(\s*(\d+(?:\.\d+)?)\s*\)"#,
            #"\.padding\s*\([^,]+,\s*(\d+(?:\.\d+)?)\s*\)"#,
            #"\.padding\s*\(\s*\)"#,
            #"(?:HStack|VStack|LazyVStack|LazyHStack)\s*\([^)]*spacing\s*:\s*(-?\d+(?:\.\d+)?)"#
        ]
        for pat in spacePatterns {
            if let m = regexMatches(pat, in: clean).first {
                if pat.contains(#"\(\s*\)"#) {
                    findings.append(Finding(
                        file: normalized, line: lineNo, rule: "no-arbitrary-space", source: src,
                        message: "Implicit .padding() uses magic default 16pt. Use .padding(DS.Space.xl) or an explicit DS.Space.* token."
                    ))
                    break
                }
                let val = substring(clean, nsRange: m.range(at: 1))
                if val != "0" && val != "0.0" {
                    let suggestion = spec.spaceValues[val].map { "Matches \($0): use \($0)." }
                        ?? "Use the 4pt macOS spacing scale from DESIGN.md (\(spec.spaceValues.sorted { (Double($0.key) ?? 0) < (Double($1.key) ?? 0) }.map { "\($0.value)=\($0.key)pt" }.joined(separator: ", ")))."
                    findings.append(Finding(
                        file: normalized, line: lineNo, rule: "no-arbitrary-space", source: src,
                        message: "Raw spacing/padding '\(val)' in UI code. \(suggestion)"
                    ))
                    break
                }
            }
        }

        // 9. Replaced raw elements at call sites (driven by *.meta.swift `replaces`)
        if !isComponentDir {
            if let meta = replacementMap["bordered Button"],
               !regexMatches(#"\.buttonStyle\s*\(\s*\.(?:bordered|borderedProminent)\b"#, in: clean).isEmpty {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "prefer-component", source: src,
                    message: "Raw bordered Button found. Use \(meta.component) instead (e.g. `\(meta.example)`)."
                ))
            }
            if let meta = replacementMap["filter TextField"],
               !regexMatches(#"\bTextField\s*\("#, in: clean).isEmpty {
                let note = meta.whenNotToUse.first.map { " (\($0.why))" } ?? ""
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "prefer-component", source: src,
                    message: "Raw TextField found outside Components. Use \(meta.component) for filtering/search (e.g. `\(meta.example)`), or Composer for multi-line prompts.\(note)"
                ))
            }
            if let meta = replacementMap["SessionSearchField"],
               !regexMatches(#"\bSessionSearchField\s*\("#, in: clean).isEmpty {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "prefer-component", source: src,
                    message: "SessionSearchField was replaced by \(meta.component). Use `\(meta.example)`."
                ))
            }
            if let meta = replacementMap["ChatRow"],
               !regexMatches(#"\bChatRow\s*\("#, in: clean).isEmpty {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "prefer-component", source: src,
                    message: "ChatRow was replaced by \(meta.component). Use `\(meta.example)`."
                ))
            }
            if let meta = replacementMap["Capsule chip"],
               !regexMatches(#"in\s*:\s*Capsule\b"#, in: clean).isEmpty {
                findings.append(Finding(
                    file: normalized, line: lineNo, rule: "prefer-component", source: src,
                    message: "Raw Capsule chip background found. Use \(meta.component) instead (e.g. `\(meta.example)`)."
                ))
            }
        }
    }

    // Whole-file structural `replaces` checks outside Components/
    if !isComponentDir {
        let sanitizedFull = sanitizedLines.joined(separator: "\n")
        let lineStarts = computeLineStarts(rawText)

        // Check icon-only Button
        if let iconMeta = replacementMap["icon-only Button"] {
            for m in regexMatches(#"\bButton\s*(?:\([^)]*\))?\s*\{[^{}]*\}\s*label:\s*\{([^{}]*)\}"#, in: sanitizedFull, options: [.dotMatchesLineSeparators]) {
                let labelBody = substring(sanitizedFull, nsRange: m.range(at: 1))
                if labelBody.contains("Image(") && !labelBody.contains("Text(") && !labelBody.contains("Label(") {
                    let ln = lineNumber(at: m.range.location, in: lineStarts)
                    let src = rawLines[min(rawLines.count - 1, ln - 1)].trimmingCharacters(in: .whitespaces)
                    findings.append(Finding(
                        file: normalized, line: ln, rule: "prefer-component", source: src,
                        message: "Raw icon-only Button found. Use \(iconMeta.component) instead (e.g. `\(iconMeta.example)`)."
                    ))
                }
            }
        }

        // Check raw setting HStack with Toggle when SettingRow is not used around it
        if let settingMeta = replacementMap["setting HStack"], !sanitizedFull.contains("SettingRow(") {
            for m in regexMatches(#"\bHStack\b[^{]*\{[^{}]*\bToggle\s*\("#, in: sanitizedFull, options: [.dotMatchesLineSeparators]) {
                let ln = lineNumber(at: m.range.location, in: lineStarts)
                let src = rawLines[min(rawLines.count - 1, ln - 1)].trimmingCharacters(in: .whitespaces)
                findings.append(Finding(
                    file: normalized, line: ln, rule: "prefer-component", source: src,
                    message: "Raw HStack with Toggle found. Use \(settingMeta.component) for macOS settings rows (e.g. `\(settingMeta.example)`)."
                ))
            }
        }
    }

    // 10. Component restyle & numeric limits
    findings.append(contentsOf: checkComponentCalls(
        in: rawText,
        sanitizedLines: sanitizedLines,
        rawLines: rawLines,
        file: normalized,
        metas: metas,
        isComponentDir: isComponentDir
    ))

    return findings.sorted {
        if $0.file != $1.file { return $0.file < $1.file }
        if $0.line != $1.line { return $0.line < $1.line }
        return $0.rule < $1.rule
    }
}

func checkThemeSync(rootURL: URL) -> Finding? {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    proc.arguments = ["swift", rootURL.appendingPathComponent("scripts/ds-theme.swift").path, "--check"]
    proc.currentDirectoryURL = rootURL
    let errPipe = Pipe()
    proc.standardError = errPipe
    proc.standardOutput = Pipe()
    do {
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            return Finding(
                file: "app/Sources/DesignSystem/DesignTokens.generated.swift",
                line: 1,
                rule: "theme-drift",
                source: "DesignTokens.generated.swift",
                message: "Generated theme differs from DESIGN.md. Run `swift scripts/ds-theme.swift`."
            )
        }
    } catch {
        return Finding(
            file: "scripts/ds-theme.swift",
            line: 1,
            rule: "theme-drift",
            source: "ds-theme.swift",
            message: "Failed to run `swift scripts/ds-theme.swift --check`: \(error)"
        )
    }
    return nil
}

func collectAllSwiftFiles(under rootURL: URL) -> [String] {
    let sourcesURL = rootURL.appendingPathComponent("app/Sources")
    guard let enumerator = FileManager.default.enumerator(at: sourcesURL, includingPropertiesForKeys: nil) else { return [] }
    var files: [String] = []
    let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
    for case let url as URL in enumerator where url.pathExtension == "swift" {
        let full = url.path
        if full.hasPrefix(prefix) {
            files.append(String(full.dropFirst(prefix.count)))
        }
    }
    return files.sorted()
}

func loadBaseline(at url: URL) -> [BaselineKey: Int] {
    guard let data = try? Data(contentsOf: url),
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Int] else {
        return [:]
    }
    var result: [BaselineKey: Int] = [:]
    for (k, count) in raw {
        let parts = k.components(separatedBy: "::")
        guard parts.count >= 3 else { continue }
        let file = parts[0]
        let rule = parts[1]
        let source = parts.dropFirst(2).joined(separator: "::")
        result[BaselineKey(file: file, rule: rule, source: source)] = count
    }
    return result
}

func saveBaseline(_ baseline: [BaselineKey: Int], to url: URL) throws {
    if baseline.isEmpty {
        try "{}\n".write(to: url, atomically: true, encoding: .utf8)
        return
    }
    var lines = ["{"]
    let sorted = baseline.sorted { $0.key < $1.key }
    for (idx, entry) in sorted.enumerated() {
        let encodedKeyData = try JSONEncoder().encode(entry.key.serialized)
        let encodedKey = String(data: encodedKeyData, encoding: .utf8) ?? "\"\""
        let comma = idx == sorted.count - 1 ? "" : ","
        lines.append("  \(encodedKey): \(entry.value)\(comma)")
    }
    lines.append("}\n")
    try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
}

func extractHookFilePath(rootURL: URL) -> String? {
    let args = CommandLine.arguments
    if let fileIdx = args.firstIndex(of: "--file"), fileIdx + 1 < args.count {
        return normalizePath(args[fileIdx + 1], rootURL: rootURL)
    }
    let stdinData = FileHandle.standardInput.readDataToEndOfFile()
    guard !stdinData.isEmpty,
          let json = try? JSONSerialization.jsonObject(with: stdinData) as? [String: Any] else {
        return nil
    }
    if let toolInput = json["tool_input"] as? [String: Any],
       let path = (toolInput["file_path"] as? String) ?? (toolInput["path"] as? String) ?? (toolInput[" Path"] as? String) {
        return normalizePath(path, rootURL: rootURL)
    }
    if let path = (json["file_path"] as? String) ?? (json["path"] as? String) {
        return normalizePath(path, rootURL: rootURL)
    }
    return nil
}

func normalizePath(_ path: String, rootURL: URL) -> String {
    let resolvedRoot = rootURL.standardizedFileURL.path
    let absURL = path.hasPrefix("/")
        ? URL(fileURLWithPath: path).standardizedFileURL
        : rootURL.appendingPathComponent(path).standardizedFileURL
    let absPath = absURL.path
    let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
    if absPath.hasPrefix(prefix) {
        return String(absPath.dropFirst(prefix.count))
    }
    return path
}

// MARK: - Main Execution

let args = Set(CommandLine.arguments.dropFirst())
let isHook = args.contains("--hook")
let isCI = args.contains("--ci")
let writeBaselineFlag = args.contains("--write-baseline")

let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
let designURL = rootURL.appendingPathComponent("DESIGN.md")
let baselineURL = rootURL.appendingPathComponent("ds-baseline.json")

do {
    let spec = try parseDesignMD(at: designURL)
    let metas = try parseComponentMetas(in: rootURL.appendingPathComponent(spec.componentFolder))

    var filesToCheck: [String] = []
    var checkTheme = true

    if isHook {
        guard let edited = extractHookFilePath(rootURL: rootURL) else { exit(0) }
        if edited == "DESIGN.md" || edited == "app/Sources/DesignSystem/DesignTokens.generated.swift" {
            if let drift = checkThemeSync(rootURL: rootURL) {
                FileHandle.standardError.write(Data("\(drift.file):\(drift.line) \(drift.rule) \(drift.message)\n".utf8))
                exit(2)
            }
            exit(0)
        }
        guard edited.hasPrefix("app/Sources/"), edited.hasSuffix(".swift") else {
            exit(0)
        }
        filesToCheck = [edited]
        checkTheme = false
    } else {
        filesToCheck = collectAllSwiftFiles(under: rootURL)
    }

    var allFindings: [Finding] = []
    var themeDriftFinding: Finding?
    if checkTheme {
        themeDriftFinding = checkThemeSync(rootURL: rootURL)
    }

    for f in filesToCheck {
        allFindings.append(contentsOf: try validateFile(relativePath: f, rootURL: rootURL, spec: spec, metas: metas))
    }

    // Kitchen Sink completeness check: report any reusable component missing from DesignLab / KitchenSink
    if !isHook {
        let ksFiles = filesToCheck.filter {
            $0 == "app/Sources/DesignSystem/DesignLab.swift" || $0.hasPrefix("app/Sources/DesignSystem/KitchenSink/")
        }
        if !ksFiles.isEmpty {
            let combinedKS = ksFiles.compactMap {
                try? String(contentsOf: rootURL.appendingPathComponent($0), encoding: .utf8)
            }.joined(separator: "\n")
            for compName in metas.keys.sorted() {
                if regexMatches("\\b\(NSRegularExpression.escapedPattern(for: compName))\\s*\\(", in: combinedKS).isEmpty {
                    allFindings.append(Finding(
                        file: "app/Sources/DesignSystem/DesignLab.swift",
                        line: 1,
                        rule: "kitchen-sink-coverage",
                        source: compName,
                        message: "Reusable component \(compName) is not rendered in DesignLab / KitchenSink. Render every component in \(spec.componentFolder) on the kitchen sink page."
                    ))
                }
            }
        }
    }

    if writeBaselineFlag {
        var newBaseline: [BaselineKey: Int] = [:]
        for f in allFindings {
            let key = BaselineKey(file: f.file, rule: f.rule, source: f.source)
            newBaseline[key, default: 0] += 1
        }
        try saveBaseline(newBaseline, to: baselineURL)
        print("Wrote \(newBaseline.values.reduce(0, +)) baseline entries to ds-baseline.json.")
        exit(themeDriftFinding == nil ? 0 : 1)
    }

    var baseline = loadBaseline(at: baselineURL)
    var currentCounts: [BaselineKey: Int] = [:]
    var unbaselinedFindings: [Finding] = []

    if let drift = themeDriftFinding {
        unbaselinedFindings.append(drift)
    }

    for f in allFindings {
        let key = BaselineKey(file: f.file, rule: f.rule, source: f.source)
        let seen = (currentCounts[key] ?? 0) + 1
        currentCounts[key] = seen
        let allowed = baseline[key] ?? 0
        if seen > allowed {
            unbaselinedFindings.append(f)
        }
    }

    if isCI {
        var staleMessages: [String] = []
        for (key, oldCount) in baseline.sorted(by: { $0.key < $1.key }) {
            let present = currentCounts[key] ?? 0
            if present < oldCount {
                staleMessages.append("ds-baseline.json:1 stale-baseline Baseline holds \(oldCount) for '\(key.serialized)' but \(present) found. Run `swift scripts/ds-validate.swift` and commit the pruned ds-baseline.json.")
            }
        }
        if !unbaselinedFindings.isEmpty || !staleMessages.isEmpty {
            for f in unbaselinedFindings {
                FileHandle.standardError.write(Data("\(f.file):\(f.line) \(f.rule) \(f.message)\n".utf8))
            }
            for m in staleMessages {
                FileHandle.standardError.write(Data("\(m)\n".utf8))
            }
            exit(1)
        }
        print("Design system check passed (0 new errors, baseline clean).")
        exit(0)
    }

    // Local / --hook mode: prune lowered counts when no new errors (or prune edited file in --hook)
    let checkedSet = Set(filesToCheck)
    var baselineChanged = false
    for (key, oldCount) in baseline {
        guard !isHook || checkedSet.contains(key.file) else { continue }
        let present = currentCounts[key] ?? 0
        if present < oldCount {
            if present == 0 {
                baseline.removeValue(forKey: key)
            } else {
                baseline[key] = present
            }
            baselineChanged = true
        }
    }
    if baselineChanged && FileManager.default.fileExists(atPath: baselineURL.path) {
        try saveBaseline(baseline, to: baselineURL)
    }

    if !unbaselinedFindings.isEmpty {
        for f in unbaselinedFindings {
            FileHandle.standardError.write(Data("\(f.file):\(f.line) \(f.rule) \(f.message)\n".utf8))
        }
        exit(isHook ? 2 : 1)
    }

    if !isHook {
        let remaining = baseline.values.reduce(0, +)
        print("Design system check passed (0 new errors, \(remaining) baseline entries).")
    }
    exit(0)
} catch {
    FileHandle.standardError.write(Data("ds-validate error: \(error.localizedDescription)\n".utf8))
    exit(isHook ? 2 : 1)
}
