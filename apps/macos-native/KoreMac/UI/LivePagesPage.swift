import SwiftUI

// The live pages of the vault in one place, and what is done with one from
// its card or its •••: another name, the pin, the trash and back.

/// Every live page (the pages the AI makes from the notes), by name: a card
/// each, with the first rows of what it said last.
struct LivePagesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: MacTokens.space4, alignment: .top)]

    var body: some View {
        let pages = store.pages.all
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                PageTitle("Live pages", count: pages.isEmpty ? nil : pages.count.formatted())
                Spacer(minLength: 0)
                StripButton(icon: "Plus", help: "New live page", action: session.newLivePage)
                    .accessibilityIdentifier("livePages.new")
            }
            .clearsWindowControls()
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, visibility.split ? MacTokens.space6 : PaneCorner.room(for: .livePages))
            .frame(height: MacTokens.pageBar)
            PageScroll {
                Group {
                    if !pages.isEmpty {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: MacTokens.space4) {
                            ForEach(pages) { LivePageTile(path: $0.path) }
                        }
                    } else if store.pages.isRead {
                        EmptyState(icon: MacRoute.livePages.tabIcon, title: "No live pages yet", detail: "Pages the AI makes from your notes.",
                                   action: ("New live page", session.newLivePage))
                            .frame(maxWidth: .infinity, minHeight: 360)
                    }
                }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.top, MacTokens.space1)
                .padding(.bottom, MacTokens.space6)
            }
        }
        .task { store.pages.list() }
    }
}

/// One page: what it says now in the inner card, then its name.
private struct LivePageTile: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @State private var card: LivePageCard?
    @State private var hovering = false

    private var entry: LivePageEntry { store.pages.pinned(path) }

    var body: some View {
        Button { session.go(.file(path)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                let frame = RoundedRectangle(cornerRadius: max(0, MacTokens.radius2xl - 6), style: .continuous)
                frame
                    .fill(MacTokens.surface)
                    .frame(height: 116)
                    .overlay { if let card { well(card.rows) } }
                    .clipShape(frame)
                    .decoration(frame.strokeBorder(MacTokens.borderStrong, lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: entry.symbol, size: 16).foregroundStyle(MacTokens.textSecondary)
                        Text(entry.name)
                            .font(MacTokens.font(MacTokens.textXs, .medium))
                            .foregroundStyle(MacTokens.text)
                    }
                    // Its line is kept while it is read, so no card jumps.
                    Text(card.map { $0.says ?? "Not opened on this Mac yet" } ?? " ")
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space2)
                .padding(.top, 10)
            }
            .padding([.horizontal, .top], 6)
            .padding(.bottom, 10)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous)
                .fill(hovering ? scheme.sunkenHover : scheme.sunken))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .contextMenu { MenuItems(items: MenuAction.livePage(entry, store: store, session: session)) }
        .reading($card, of: path, in: store)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.name, card?.says].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("livePages.page")
    }

    @ViewBuilder private func well(_ rows: [LivePageSummary.Row]) -> some View {
        if rows.isEmpty {
            Text("Open it once here to see what it says.")
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, MacTokens.space5)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .bottom, spacing: MacTokens.space3) {
                        Text(row.title).foregroundStyle(MacTokens.text)
                            .frame(width: row.bars == nil ? nil : 92, alignment: .leading)
                        if let bars = row.bars, !bars.isEmpty {
                            LivePageBars(bars: bars, ink: MacTokens.textMuted, quiet: MacTokens.accent)
                        } else {
                            Spacer(minLength: 0)
                            if let detail = row.detail { Text(detail).foregroundStyle(MacTokens.textSecondary) }
                        }
                    }
                    .frame(minHeight: 24)
                }
            }
            .font(MacTokens.meta)
            .lineLimit(1)
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, 14)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

extension MacSession {
    /// A live page is made by asking: a new chat, with the ask begun.
    func newLivePage() {
        chat.newChat()
        chatDraft = "Make a live page that shows "
        go(.chat)
    }
}

extension MenuAction {
    /// A live page's menu, on its card.
    static func livePage(_ page: LivePageEntry, store: VaultStore, session: MacSession) -> [MenuAction] {
        let pinned = store.isPinned(page: page.path)
        return groups(
            [.button("Open", icon: "ArrowRight") { session.go(.file(page.path)) },
             .button("Rename…", icon: "Pencil") { LivePageActions.rename(page, store: store, session: session) },
             .button("Ask to change it", icon: "Sparkles") { LivePageActions.ask(page, in: session) },
             .button(pinned ? "Unpin" : "Pin", icon: pinned ? "PinOff" : "Pin") { store.togglePin(VaultPin(kind: .page, target: page.path)) }],
            [.button("Move to Trash", icon: "Trash", destructive: true) { FileActions.trashFile(page.path, named: page.name, store: store, session: session) }])
    }
}

extension LivePageActions {
    /// Opens the page, with its chat beside it.
    static func ask(_ page: LivePageEntry, in session: MacSession) {
        session.go(.file(page.path))
        session.ask(about: page.path, beside: nil)
    }

    static func rename(_ page: LivePageEntry, store: VaultStore, session: MacSession) {
        // The other names, to refuse a second page of one.
        store.pages.list()
        session.show(NameDialog("Rename live page", initial: page.name, ok: "Rename", limit: LivePageManifest.nameLimit,
                                hint: { "Pins and permissions stay. The title inside the page doesn’t change." },
                                problem: { store.pages.problem($0, for: page.path) }) { name in
            do { try store.renameLivePage(page.path, to: name) } catch { FileActions.fail(error, doing: "rename the page") }
        })
    }
}
