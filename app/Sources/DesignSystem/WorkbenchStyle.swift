import SwiftUI

enum WorkbenchStyle {
    static let sidebarWidth: CGFloat = 242
    static let readingWidth: CGFloat = 704
    static let sidebarMotion = Animation.spring(response: 0.34, dampingFraction: 0.94)
    static let detailMotion = Animation.spring(response: 0.24, dampingFraction: 1)

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.098) : Color(red: 0.991, green: 0.988, blue: 0.98)
    }

    static func shell(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.08) : Color(red: 0.92, green: 0.915, blue: 0.9)
    }
}
