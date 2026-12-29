import SwiftUI

/// Every live page of the vault (the pages the AI makes from the notes), by
/// name: what each says now, and its first rows small.
struct LivePagesScreen: View {
    @Environment(VaultStore.self) private var store
    @State private var change: FileChange?

    var body: some View {
        let pages = store.pages.all
        PageScroll {
            LazyVStack(spacing: Tokens.space3) {
                ForEach(pages) { page in
                    LivePageEntryCard(page: page) { change = $0 }
                }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space3)
            .padding(.bottom, Tokens.space6)
        }
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if pages.isEmpty, store.pages.isRead {
                EmptyState(title: "No live pages yet", icon: "Sym-pulse", message: "Pages the AI makes from your notes.",
                           action: ("New live page", { ChatArrival.newLivePage.open() }))
            }
        }
        .koreCollectionTitle("Live pages", count: pages.count, withBack: true)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { ChatArrival.newLivePage.open() } label: { Label("New live page", image: "Plus") }
                    .accessibilityIdentifier("live-pages.new")
            }
        }
        .changesFiles($change)
        .task { store.pages.list() }
    }
}

/// One page as a card: a tap opens it, holding it brings what can be done.
private struct LivePageEntryCard: View {
    let page: LivePageEntry
    let ask: (FileChange) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var card: LivePageCard?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous)
        NavigationLink(value: FileRoute.page(page.path)) {
            LivePageFace(entry: page, card: card, title: .kore(.row, .semibold), unread: "Not opened on this iPhone yet")
                .padding(.horizontal, KoreLayout.cardContent)
                .padding(.vertical, 14)
                .background(shape.fill(Color(token: Tokens.surface)))
                .contentShape(shape)
        }
        .buttonStyle(KorePressStyle(shape: AnyShape(shape)))
        .contextMenu {
            Section(page.name) {
                Button { openNote.route(.page(page.path)) } label: { MenuLabel("Open", icon: "ArrowRight") }
                Button { ask(.rename(page.path)) } label: { MenuLabel("Rename…", icon: "Pencil") }
                Button { ChatArrival.page(page).open() } label: { MenuLabel("Ask to change it", icon: "Sparkles") }
                PinMenuButton(pinned: store.isPinned(page: page.path)) { store.togglePin(VaultPin(kind: .page, target: page.path)) }
            }
            TrashMenuButton { ask(.trash(page.path)) }
        }
        .reading($card, of: page.path, in: store)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([page.name, card?.says].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("live-pages.page")
    }
}

/// What a live page's card shows, here and in the chat: its name, what it says
/// now and its first rows.
struct LivePageFace: View {
    let entry: LivePageEntry
    let card: LivePageCard?
    let title: Font
    /// Said of a page this iPhone has not opened.
    var unread: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: entry.symbol, size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(entry.name).font(title).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                Spacer(minLength: Tokens.space2)
                if card?.isGone != true { KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted)) }
            }
            // Its line is kept while it is read, so nothing jumps.
            Text(card.map { $0.says ?? unread ?? " " } ?? " ").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
            if let rows = card?.rows, !rows.isEmpty {
                VStack(spacing: Tokens.space1) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in LivePageFaceRow(row: row) }
                }
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row of the page: what there was over time as small bars, and the
/// silence they end with as an accent line.
private struct LivePageFaceRow: View {
    let row: LivePageSummary.Row
    @ScaledMetric(relativeTo: .footnote) private var titleWidth: CGFloat = 104

    var body: some View {
        HStack(alignment: .bottom, spacing: Tokens.space3) {
            Text(row.title).foregroundStyle(Color(token: Tokens.text))
                .frame(width: row.bars == nil ? nil : titleWidth, alignment: .leading)
            if let bars = row.bars, !bars.isEmpty {
                LivePageBars(bars: bars, ink: Color(token: Tokens.textMuted), quiet: Color(token: Tokens.accent))
            } else {
                Spacer(minLength: 0)
                if let detail = row.detail { Text(detail).foregroundStyle(Color(token: Tokens.textSecondary)) }
            }
        }
        .font(.kore(.meta))
        .lineLimit(1)
        .frame(minHeight: 20)
    }
}
