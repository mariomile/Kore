import SwiftUI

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

    private var first: [CardItem] { items.prefix(cardsAtOnce).map(content) }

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
            let first = first, vault = store.vault
            let rest = items.dropFirst(cardsAtOnce).prefix(cardsReadAhead).map(content)
            await Task.detached(priority: .userInitiated) { CardItem.readLooks(first, in: vault) }.value
            guard !Task.isCancelled else { return }
            measured = true
            let ahead = Task.detached(priority: .utility) {
                for start in stride(from: 0, to: rest.count, by: cardsAtOnce) {
                    guard !Task.isCancelled else { return }
                    CardItem.readLooks(rest[start..<min(start + cardsAtOnce, rest.count)], in: vault)
                }
            }
            await withTaskCancellationHandler { await ahead.value } onCancel: { ahead.cancel() }
        }
    }
}

private let cardsAtOnce = 60, cardsReadAhead = 3000

/// A file's picture filling the space it is given, its top kept when it does
/// not fit. It fades in the first time; one still in memory is there at once.
struct CardPicture: View {
    let file: CardFile
    var alignment: Alignment = .center
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        MacTokens.surfaceHover
            .overlay(alignment: alignment) {
                if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFill().transition(.opacity)
                } else if failed {
                    KoreIcon(name: file.kind.icon, size: 20).foregroundStyle(MacTokens.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipped()
            // A lazy stack keeps the state of cards scrolled away: the
            // picture is let go, the shared cache decides what stays.
            .onAppear { image = CardPictures.shared.cached(file) }
            .onDisappear { image = nil }
            .task(id: file) {
                if let ready = CardPictures.shared.cached(file) { return image = ready }
                let drawn = await CardPictures.shared.picture(file)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) { image = drawn }
                failed = drawn == nil
            }
            .accessibilityHidden(true)
    }
}
