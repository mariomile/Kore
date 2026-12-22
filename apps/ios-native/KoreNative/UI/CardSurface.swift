import SwiftUI

/// The iPhone's inks, type and insets for what a card shows (FileCardContent).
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

/// Two columns of cards, each as tall as what it shows, dealt row by row so
/// the order still reads left to right. They appear once the first ones know
/// their height, so none jumps.
struct CardColumns<Item: Identifiable, Card: View>: View {
    let items: [Item]
    /// What the card of an item draws.
    let content: (Item) -> CardItem
    @ViewBuilder let card: (Item) -> Card
    @Environment(VaultStore.self) private var store
    @State private var measured = false

    private var first: [CardItem] { items.prefix(CardItem.atOnce).map(content) }

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            if measured || CardItem.looksKnown(first, in: store.vault) {
                ForEach(0..<2, id: \.self) { column in
                    LazyVStack(spacing: Tokens.space3) {
                        ForEach(stride(from: column, to: items.count, by: 2).map { items[$0] }) { card($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: first) {
            await CardItem.read(items.map(content), in: store.vault) { measured = true }
        }
    }
}
