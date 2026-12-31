import SwiftUI

/// The home of the Notes tab: the notes opened last as cards, Pinned as
/// tiles, every folder with its newest notes, every type in the vault's order,
/// then the vault's other lists. Edit takes a pin away, drags it elsewhere, or adds one.
struct NotesHomeList: View, Equatable {
    /// Its actions reach the stack through bindings that stay the same, so a
    /// redraw of the screen around it (a note pushed) is never its own; what
    /// it shows changes through the store and its own state.
    static func == (_: Self, _: Self) -> Bool { true }

    /// The lists that are pages of their own.
    enum Page { case canvases, livePages, memory, activity, recentlyDeleted, settings }

    let zoom: Namespace.ID
    let open: (VaultPin) -> Void
    let allNotes: () -> Void
    let page: (Page) -> Void
    let openNote: (NoteSummary) -> Void
    let newNote: () -> Void
    let removeType: (NoteType) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @State private var syncShown = false
    @State private var peeksOnce = Once<PeeksKey, [FolderPeek]>()
    /// Nil until the vault's boards are counted.
    @State private var boards: Int?
    /// The folders of the files that are no notes.
    @State private var fileFolders: [String] = []
    @State private var hasMemory = false
    /// The types are put in order.
    @State private var ordering = false
    @State private var dragging: String?

    /// As many as the menu of the bar's Notes shows, and an empty search.
    static let recentCount = 6

    var body: some View {
        // Nothing to list yet: the first step is to write.
        let bare = store.loaded && store.notes.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            NotesHomeTop(settings: { page(.settings) }, newNote: newNote)
                .padding(.top, Tokens.space1)
            SyncStatusRow { syncShown = true }
            // The page says over an empty screen that the vault can't be read.
            if !store.loadFailed {
                if bare { firstNote } else { recent }
                PinnedTiles(bare: bare, open: open, openNote: openNote, removeType: removeType)
                if !bare {
                    folders
                    types
                }
                others
                    .padding(.top, Tokens.space6 + Tokens.space1)
                    .padding(.bottom, Tokens.space6)
            }
        }
        .sheet(isPresented: $syncShown) { SettingsSheet(start: .sync) }
        .task(id: store.vault.root) { await readPlaces() }
        .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { _ in Task { await readPlaces() } }
    }

    // MARK: Recently opened

    @ViewBuilder private var recent: some View {
        let lately = store.lately(Self.recentCount)
        HomeHeading(lately.heading) {
            Button(action: allNotes) {
                HStack(spacing: Tokens.space1) {
                    Text("All notes").font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Text(store.notes.count.formatted()).monospacedDigit().foregroundStyle(Color(token: Tokens.textSecondary))
                    KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("All notes, \(noteCountLabel(store.notes.count))")
            .accessibilityAddTraits(.isButton)
        }
        RecentRow(notes: lately.notes, zoom: zoom, open: openNote)
    }

    private var firstNote: some View {
        Button(action: newNote) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: "NotePlus", size: KoreLayout.glyphSize)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                VStack(alignment: .leading, spacing: Tokens.space1 / 2) {
                    Text("Write your first note").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Text("It shows here as a card, with its picture.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(Tokens.cardPadding)
            .modifier(CardSurface())
        }
        .buttonStyle(PressScaleStyle())
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.top, Tokens.space4)
    }

    // MARK: Folders and types

    /// What `folders` reads.
    private struct PeeksKey: Equatable { let notes: Int, fileFolders: [String] }

    @ViewBuilder private var folders: some View {
        let peeks = peeksOnce(PeeksKey(notes: store.notesVersion, fileFolders: fileFolders)) {
            FolderPeek.children(of: "", notes: Array(store.filed), fileFolders: fileFolders)
        }
        if !peeks.isEmpty {
            HomeHeading("Folders")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.space3), count: 2), spacing: Tokens.space3) {
                ForEach(peeks, id: \.path) { peek in
                    FolderCard(folder: peek) { open(VaultPin(kind: .folder, target: peek.path)) }
                        .contextMenu { FolderPinMenu(path: peek.path) }
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
    }

    @ViewBuilder private var types: some View {
        if !store.types.isEmpty {
            let moves = ordering && store.types.count > 1
            HomeHeading("Types") {
                if store.types.count > 1 { EditTilesButton(editing: $ordering) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home-types-label")
            TilePairs {
                ForEach(store.types, id: \.key) { type in
                    typeSlot(type, moves: moves)
                        .onDrop(of: [.text], delegate: TileDrop(target: type.key, dragging: $dragging, move: store.moveType))
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home-types")
        }
    }

    /// A type's tile: it opens the type, or in Edit is dragged to its place.
    @ViewBuilder private func typeSlot(_ type: NoteType, moves: Bool) -> some View {
        let tile = PlaceTile(icon: type.symbol ?? "Sym-widget", glyph: type.glyph, title: type.name, subtitle: noteCountLabel(store.noteCount(ofType: type.key)))
        if moves {
            tile
                .modifier(DragsTile(id: type.key, dragging: $dragging))
                .overlay(alignment: .trailing) {
                    KoreIcon(name: "List", size: 18)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .padding(.trailing, Tokens.space3)
                        .allowsHitTesting(false)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Reorder \(type.name)")
                .transition(.identity)
        } else {
            Button { open(VaultPin(kind: .type, target: type.key)) } label: { tile }
                .buttonStyle(PressScaleStyle())
                .contextMenu {
                    PinMenuButton(pinned: store.isPinned(type: type.key)) { store.togglePin(VaultPin(kind: .type, target: type.key)) }
                    RemoveTypeButton { removeType(type) }
                }
                .transition(.identity)
        }
    }

    // MARK: The other lists

    private var others: some View {
        Card {
            PlaceRow(icon: "BoardView", title: "Canvases", count: boards, counted: { "\($0) \($0 == 1 ? "canvas" : "canvases")" }) { page(.canvases) }
            PlaceRow(icon: "Sym-pulse", title: "Live pages", count: store.pages.isRead ? store.pages.all.count : nil,
                     counted: { "\($0) \($0 == 1 ? "live page" : "live pages")" }) { page(.livePages) }
            if hasMemory { PlaceRow(icon: "Notebook", title: "Memory") { page(.memory) } }
            PlaceRow(icon: "History", title: "Activity") { page(.activity) }
            if cloud.connected || VersionsDemo.on {
                PlaceRow(icon: "Trash", title: "Recently deleted") { page(.recentlyDeleted) }
            }
        }
    }

    /// What the notes' list doesn't hold.
    private func readPlaces() async {
        let vault = store.vault
        store.pages.list()
        hasMemory = await MemoryStore.isSetUp(root: vault.root)
        let files = await Task.detached(priority: .utility) {
            let files = vault.files()
            return (boards: CanvasLibrary.entries(files).count { !$0.archived }, folders: Set(files.map(\.folder)).sorted())
        }.value
        boards = files.boards
        fileFolders = files.folders
    }
}

/// A section's name over its cards, on the words' edge, with what it offers
/// at the other end.
struct HomeHeading<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Tokens.space2) {
            Text(title)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .font(.kore(.secondary))
        .frame(minHeight: KoreLayout.target)
        .padding(.horizontal, Tokens.screenMargin + Tokens.space1)
        .padding(.top, Tokens.space4)
    }
}
