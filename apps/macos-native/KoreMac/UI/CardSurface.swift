import SwiftUI

/// The Mac's inks, type and insets for what a card shows (FileCardContent).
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

    @MainActor static func board(_ thumbnail: CanvasLibrary.Thumbnail) -> some View { CanvasThumbnail(thumbnail: thumbnail) }
}

/// A grid card's surface (grid-card-classes.ts): the page's surface one
/// step above the sunken ground, no border, a soft shadow that lifts a tier
/// on hover.
struct GridCardSurface: ViewModifier {
    let hovering: Bool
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

/// Cards dealt left to right into as many columns as fit at 240 pt and up,
/// each column as tall as what its cards show (all-notes-grid.tsx dealIntoColumns).
/// They appear once the first ones know their height, so none jumps; the ones
/// further down are read before a scroll reaches them.
struct CardColumns<Item: Identifiable, Card: View>: View {
    let items: [Item]
    /// What the card of an item draws.
    let content: (Item) -> CardItem
    @ViewBuilder let card: (Item) -> Card
    @Environment(VaultStore.self) private var store
    @State private var count = 3
    @State private var measured = false

    private var first: [CardItem] { items.prefix(CardItem.atOnce).map(content) }

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space4) {
            if measured || CardItem.looksKnown(first, in: store.vault) {
                ForEach(0..<count, id: \.self) { column in
                    LazyVStack(spacing: MacTokens.space4) {
                        ForEach(stride(from: column, to: items.count, by: count).map { items[$0] }) { card($0) }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: Int.self) {
            max(1, Int(($0.size.width + MacTokens.space4) / (240 + MacTokens.space4)))
        } action: { count = $0 }
        .task(id: first) {
            await CardItem.read(items.map(content), in: store.vault) { measured = true }
        }
    }
}
