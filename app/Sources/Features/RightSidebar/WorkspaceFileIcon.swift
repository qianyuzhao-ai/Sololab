import SwiftUI

struct WorkspaceFileIcon: View {
    let name: String
    let isDirectory: Bool
    let isExpanded: Bool
    let isSymbolic: Bool
    var muted = false

    private enum Visual {
        case glyph(String, Color)
        case symbol(String, Color)
    }

    private var visual: Visual {
        if isSymbolic && !isDirectory {
            return .symbol("link", muted ? DS.Color.contentTertiary : DS.Color.contentSecondary)
        }
        if isDirectory {
            let icon = isSymbolic ? "folder.badge.gearshape" : (isExpanded ? "folder.fill" : "folder")
            return .symbol(icon, muted ? DS.Color.contentTertiary : DS.Color.contentSecondary)
        }
        let lower = name.lowercased()
        if lower == ".gitignore" || lower == ".gitattributes" || lower == ".gitmodules" {
            return .symbol("diamond.fill", muted ? DS.Color.contentTertiary : DS.Color.folderRed)
        }
        let ext = (lower as NSString).pathExtension
        switch ext {
        case "md", "markdown", "mdx":
            return .glyph("M↓", muted ? DS.Color.contentTertiary : DS.Color.folderBlue)
        case "json", "yaml", "yml", "toml", "plist":
            return .glyph("{}", muted ? DS.Color.contentTertiary : DS.Color.folderOrange)
        case "swift":
            return .symbol("swift", muted ? DS.Color.contentTertiary : DS.Color.folderOrange)
        case "rs":
            return .symbol("gearshape.2", muted ? DS.Color.contentTertiary : DS.Color.agentAntigravity)
        case "ts", "tsx", "js", "jsx", "py", "sh", "zsh", "c", "cpp", "h", "hpp", "go", "html", "css":
            return .symbol("chevron.left.forwardslash.chevron.right", muted ? DS.Color.contentTertiary : DS.Color.codeKeyword)
        case "png", "jpg", "jpeg", "webp", "gif", "svg", "heic", "icns":
            return .symbol("photo", muted ? DS.Color.contentTertiary : DS.Color.folderPurple)
        default:
            return .symbol(ComposerAttachment(name).symbol, muted ? DS.Color.contentTertiary : DS.Color.contentSecondary)
        }
    }

    var body: some View {
        Group {
            switch visual {
            case let .glyph(text, color):
                Text(text)
                    .font(DS.Typography.captionMedium)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(color)
            case let .symbol(systemName, color):
                Image(systemName: systemName)
                    .font(DS.Typography.caption)
                    .foregroundStyle(color)
            }
        }
        .frame(width: DS.Size.fileIconWidth, alignment: .center)
        .accessibilityHidden(true)
    }
}

struct WorkspaceGitStatusDot: View {
    let status: GitFileChange.Status

    private var color: Color {
        switch status {
        case .added, .untracked:
            DS.Color.statusSuccess
        case .modified, .renamed:
            DS.Color.statusWarning
        case .deleted, .conflicted:
            DS.Color.statusDanger
        }
    }

    var body: some View {
        InspectorDot(color: color, label: status.title)
            .help(status.title)
    }
}
