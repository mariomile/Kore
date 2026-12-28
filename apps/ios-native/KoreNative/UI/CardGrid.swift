import SwiftUI

// The grid of cards and what its cards are drawn from, the same in both apps.
// Each app names its inks, type and measures in `CardStyle`.

/// Cards dealt left to right into columns, each as tall as what its cards
/// show, so the order still reads left to right. New cards take the place of
/// the ones on screen once the first of them know their height: none jumps.
struct CardColumns<Item: Identifiable, Card: View>: View {
    let items: [Item]
    /// What the card of an item draws.
    let content: (Item) -> CardItem
    @ViewBuilder let card: (Item) -> Card
    @Environment(VaultStore.self) private var store
    @State private var width: CGFloat = 0
    @State private var read: (first: [CardItem], items: [Item])?
    /// PROBE, not to ship: "even" lays the columns with `EvenColumns`, at once when it changes.
    @AppStorage("KoreProbeCards") private var probe = ""

    private struct Reading: Equatable { let first: [CardItem], count: Int }

    var body: some View {
        let first = items.prefix(CardItem.atOnce).map(content)
        let ready = read?.first == first || CardItem.looksKnown(first, in: store.vault)
        let shown = ready ? items : read?.items ?? []
        let count = CardStyle.columns(in: width)
        DealtColumns(items: shown, count: count, even: probe == "even", card: card)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .task(id: Reading(first: first, count: items.count)) {
                await CardItem.read(items.map(content), in: store.vault) { read = (first, items) }
            }
    }
}

/// `items` dealt left to right into `count` columns.
struct DealtColumns<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let count: Int
    let even: Bool
    let card: (Item) -> Card

    var body: some View {
        if even {
            EvenColumns(spacing: CardStyle.columnGap) { columns }
        } else {
            HStack(alignment: .top, spacing: CardStyle.columnGap) { columns }
        }
    }

    private var columns: some View {
        ForEach(0..<count, id: \.self) { column in
            LazyVStack(spacing: CardStyle.columnGap) {
                ForEach(stride(from: column, to: items.count, by: count).map { items[$0] }) { card($0) }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
        }
    }
}

/// Columns of one width, side by side from the top. An `HStack` first asks
/// each column how narrow and how wide it can be, and every card on screen
/// wraps its words again for each answer; here each is asked at its own width.
struct EvenColumns: Layout {
    let spacing: CGFloat

    private func column(of width: CGFloat, count: Int) -> ProposedViewSize {
        ProposedViewSize(width: max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count)), height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        guard !subviews.isEmpty else { return CGSize(width: width, height: 0) }
        let column = column(of: width, count: subviews.count)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(column).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let column = column(of: bounds.width, count: subviews.count)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index) * ((column.width ?? 0) + spacing), y: bounds.minY), proposal: column)
        }
    }
}

/// A note's own picture, across the top of its card.
struct NotePicture: View {
    let picture: NoteLook.Picture

    var body: some View { CardPicture(file: picture.file).aspectRatio(picture.shown, contentMode: .fit) }
}

/// A file's picture filling the space it is given, its top kept when it does
/// not fit. It fades in the first time; one still in memory is there at once.
struct CardPicture: View {
    let file: CardFile
    var alignment: Alignment = .center
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        CardStyle.surfaceHover
            .overlay(alignment: alignment) {
                if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFill().transition(.opacity)
                } else if failed {
                    // Says so where there is room for words.
                    ViewThatFits {
                        HStack(spacing: CardStyle.gap) {
                            KoreIcon(name: file.kind.icon, size: 20)
                            Text("No preview").font(CardStyle.meta).lineLimit(1).fixedSize()
                        }
                        KoreIcon(name: file.kind.icon, size: 20)
                    }
                    .foregroundStyle(CardStyle.textSecondary)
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
                withAnimation(.koreFade) { image = drawn }
                failed = drawn == nil
            }
            .accessibilityHidden(true)
    }
}

/// What a note's card shows, read off the main thread. The look last read
/// stays while a newer version of the note is read.
struct NoteLookReader<Content: View>: View {
    let note: NoteSummary
    @ViewBuilder let content: (NoteLook?) -> Content
    @Environment(VaultStore.self) private var store
    @State private var fresh: NoteLook?
    /// Bumped when the vault's file names are known and a picture was missing.
    @State private var tries = 0

    private struct Reading: Equatable { let note: NoteSummary, tries: Int }

    var body: some View {
        // Read even when a look is known: SwiftUI redraws only for the state a
        // body reads, and an unsettled look waits for this one.
        let last = fresh
        let known = CardPreviews.shared.known(note, in: store.vault)
        content(known ?? last)
            .task(id: Reading(note: note, tries: tries)) {
                let vault = store.vault
                if let known, known.isSettled { return fresh = known }
                let read = await Task.detached(priority: .userInitiated) { [note] in CardPreviews.shared.read(note, in: vault) }.value
                guard !Task.isCancelled else { return }
                fresh = read
            }
            .onReceive(NotificationCenter.default.publisher(for: AttachmentNames.built)) { _ in
                // Also while the first reading is still on its way: it may
                // have looked before the names were there.
                if (known ?? fresh)?.isSettled != true { tries += 1 }
            }
    }
}

/// A file's look: what its name promises, then what its header says, read off
/// the main thread.
struct FileLookReader<Content: View>: View {
    let file: VaultFile
    @ViewBuilder let content: (CardFile, CardLook) -> Content
    @Environment(VaultStore.self) private var store
    @State private var fresh: CardLook?

    var body: some View {
        let card = CardFile(file, in: store.vault)
        // Read even when a look is known, as in NoteLookReader.
        let last = fresh
        let known = CardLooks.shared.known(card)
        content(card, known ?? last ?? CardLook(named: card.url))
            .task(id: card) {
                if let known, known.isSettled { return }
                fresh = await Task.detached(priority: .userInitiated) { CardLooks.shared.read(card) }.value
            }
    }
}
