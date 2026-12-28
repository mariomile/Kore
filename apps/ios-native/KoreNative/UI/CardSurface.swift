import SwiftUI

/// The iPhone's inks, type and measures for its cards (CardGrid, FileCardContent).
enum CardStyle {
    static let surface = Color(token: Tokens.surface)
    static let surfaceHover = Color(token: Tokens.surfaceHover)
    static let text = Color(token: Tokens.text)
    static let textSecondary = Color(token: Tokens.textSecondary)
    static let hairline = Color(token: Tokens.border)
    static let edge = Color(token: Tokens.rule)
    static let scrim = Color(token: Tokens.scrim)
    static let onScrim = Color(token: Tokens.onScrim)

    static var title: Font { .inter(15, .semibold) }
    static var meta: Font { .inter(12) }
    static var metaStrong: Font { .inter(12, .medium) }

    static let gap = Tokens.space2
    static let inset = Tokens.space3
    static let titleInset = Tokens.space3
    static let iconRow: CGFloat = 84

    static var radius: CGFloat { Tokens.radiusLg }
    static var sheetRadius: CGFloat { Tokens.radiusMd }

    static let columnGap = Tokens.space3
    static func columns(in width: CGFloat) -> Int { 2 }

    @MainActor static func board(_ thumbnail: CanvasLibrary.Thumbnail) -> some View { CanvasThumbnailView(thumbnail: thumbnail) }
}

/// A grid card's surface: rounded, with no border. In a dark theme a hairline
/// inside the edge keeps a dark picture a card.
struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color(token: Tokens.surface))
            .clipShape(shape)
            .overlay { if scheme == .dark { shape.strokeBorder(Color(token: Tokens.border)).allowsHitTesting(false) } }
            .contentShape(shape)
    }
}
