import SwiftUI

/// The Mac's inks, type and measures for its cards (CardGrid, FileCardContent).
enum CardStyle {
    static var surface: Color { MacTokens.surface }
    static var surfaceHover: Color { MacTokens.surfaceHover }
    static var text: Color { MacTokens.text }
    static var textSecondary: Color { MacTokens.textSecondary }
    static let hairline = MacTokens.border
    static let edge = MacTokens.borderStrong
    static let scrim = MacTokens.scrim
    static let onScrim = MacTokens.onScrim

    static var title: Font { MacTokens.headline }
    static var meta: Font { MacTokens.meta }
    static var metaStrong: Font { MacTokens.font(MacTokens.text2xs, .medium) }

    static let gap = MacTokens.space2
    static let inset: CGFloat = 14
    static let titleInset = MacTokens.space4
    static let iconRow: CGFloat = 96

    static var radius: CGFloat { MacTokens.radiusLg }
    static var sheetRadius: CGFloat { MacTokens.radiusMd }

    /// The cards under an answer: their size, their picture's height, how far
    /// the row reaches into the page's margins, and the room a shadow takes.
    static let answerCard = CGSize(width: 168, height: 196)
    static let answerPicture: CGFloat = 78
    static let answerBleed = MacTokens.pageGutter
    static let answerLift: CGFloat = 14
    static var answerWords: Font { MacTokens.font(MacTokens.textXs) }

    static let columnGap = MacTokens.space4
    /// As many as fit at 240 pt and up (all-notes-grid.tsx dealIntoColumns).
    static func columns(in width: CGFloat) -> Int {
        width > 0 ? max(1, Int((width + columnGap) / (240 + columnGap))) : 3
    }

    @MainActor static func board(_ thumbnail: CanvasLibrary.Thumbnail) -> some View { CanvasThumbnail(thumbnail: thumbnail) }
}

/// A grid card's surface (grid-card-classes.ts): the page's surface one
/// step above the sunken ground, no border, a soft shadow that lifts a tier
/// on hover.
struct GridCardSurface: ViewModifier {
    // Read the hover state here so moving across cards only updates the
    // shadow, leaving the note's preview and property chips alone.
    @Binding var hovering: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        // minWidth 0: a card is its column's width whatever it holds; what
        // won't fit is clipped by the card, never widens it past the column.
        content
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            // The card's content is clipped to it, its shadow is not: clipped
            // after the background, the lift never showed outside the card.
            .clipShape(shape)
            // The resting shadow stays put and the lifted one fades in over
            // it: only an opacity moves, never a blur radius redrawn per frame.
            .background {
                ZStack {
                    shape.fill(MacTokens.surface)
                        .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
                        .opacity(hovering ? 1 : 0)
                    shape.fill(MacTokens.surface)
                        .shadow(color: .black.opacity(0.05), radius: 1.5, y: 1)
                }
                .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.15), value: hovering)
            }
            // On a dark ground a shadow shows little: a hairline inside the
            // edge keeps a dark picture a card.
            .overlay { if scheme == .dark { shape.strokeBorder(MacTokens.border).allowsHitTesting(false) } }
            .contentShape(shape)
    }
}
