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

    /// The cards under an answer: their size, their picture's height, how far
    /// the row reaches into the page's margins, and the room a shadow takes.
    static let answerCard = CGSize(width: 164, height: 204)
    static let answerPicture: CGFloat = 86
    static let answerBleed = Tokens.space4
    static let answerLift: CGFloat = 0
    static var answerWords: Font { .inter(13) }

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

/// The ground of a card under an answer: a grid card's, or a quiet tone where
/// there is nothing to open.
struct AnswerCardSurface: ViewModifier {
    let quiet: Bool

    func body(content: Content) -> some View {
        if quiet {
            content.background(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        } else {
            content.modifier(CardSurface())
        }
    }
}

/// What helps move a row of cards besides a swipe: nothing on the iPhone.
struct CardRowControls: ViewModifier {
    let place: CardRowPlace
    let focused: Bool
    let turn: (Int) -> Void

    func body(content: Content) -> some View { content }
}

extension View {
    /// A press on a card under an answer.
    func answerCardButton() -> some View { buttonStyle(PressScaleStyle(scale: 0.98)) }
}
