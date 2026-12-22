import SwiftUI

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

/// A file's picture filling the space it is given, its top kept when it does
/// not fit. It fades in the first time; one still in memory is there at once.
struct CardPicture: View {
    let file: CardFile
    var alignment: Alignment = .center
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Color(token: Tokens.surfaceHover)
            .overlay(alignment: alignment) {
                if let image {
                    Image(decorative: image, scale: 3).resizable().scaledToFill().transition(.opacity)
                } else if failed {
                    KoreIcon(name: file.kind.icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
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

/// Reads what a note's card shows, off the main thread. The look last read
/// stays while a newer version of the note is read.
struct NoteLookReader<Content: View>: View {
    let note: NoteSummary
    @ViewBuilder let content: (NoteLook?) -> Content
    @Environment(VaultStore.self) private var store
    @State private var fresh: NoteLook?

    var body: some View {
        content(CardPreviews.shared.known(note, in: store.vault) ?? fresh)
            .task(id: note) {
                let vault = store.vault
                if let known = CardPreviews.shared.known(note, in: vault) { return fresh = known }
                let read = await Task.detached(priority: .userInitiated) { [note] in CardPreviews.shared.read(note, in: vault) }.value
                guard !Task.isCancelled else { return }
                fresh = read
            }
    }
}
