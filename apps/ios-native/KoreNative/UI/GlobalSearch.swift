import SwiftUI

/// Opens global search: pulling down from the top of a root screen
/// (Spotlight's gesture, Kore's mobile/pull-to-search.tsx) does. Absent while
/// the keyboard is up, as Kore's is off while typing.
struct OpenSearchAction: Equatable {
    let run: () -> Void
    func callAsFunction() { run() }
    /// The app installs one, and every one opens the same sheet: equal, so
    /// a redraw of the app's root does not redraw every screen that reads it
    /// (see `OpenNoteAction.stack`).
    static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var openSearch: OpenSearchAction? = nil
}

/// The rows of global search, drawn again only when the notes or the words
/// that found them change, not on every letter typed in the field above.
private struct GlobalSearchRows: View, Equatable {
    let notes: [NoteSummary]
    let words: String
    let zoom: Namespace.ID
    /// Search has opened: the rows rise in, one after the other.
    let arrived: Bool
    /// The note's type, named on its place line.
    let typeOf: (String) -> NoteType?
    let open: (NoteSummary) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (a: Self, b: Self) -> Bool { a.arrived == b.arrived && a.words == b.words && a.notes == b.notes }

    var body: some View {
        // Every row says where its note lives and what it is, so two notes
        // with one name read apart without a folder hint (Rex's session rows).
        let firstScreen = notes.prefix(10).map(\.id), marked = SearchHelp.words(words)
        LazyVStack(spacing: 0) {
            ForEach(notes) { note in
                let turn = Double(firstScreen.firstIndex(of: note.id) ?? firstScreen.count)
                NoteRowButton(note: note, zoom: zoom, open: { note in
                    // The note opens on the words that found it.
                    IntentInbox.shared.anchor = words.isEmpty ? nil : NoteAnchor(path: note.path, spot: .words(words))
                    open(note)
                }, swipe: true) { SearchNoteRow(note: note, words: marked, place: NotePlace.line(path: note.path, typeName: typeOf(note.path)?.name) ?? "") }
                .opacity(arrived ? 1 : 0)
                .offset(y: arrived || reduceMotion ? 0 : Tokens.space3)
                .animation(arrived && !reduceMotion ? .koreSmooth.delay(turn * 0.016) : .koreFade, value: arrived)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space4)
    }
}

/// A note search found, with its first picture before its words.
private struct SearchNoteRow: View {
    let note: NoteSummary
    let words: [String]
    let place: String

    var body: some View {
        NoteLookReader(note: note) { look in
            HStack(spacing: Tokens.space3) {
                if let picture = look?.picture {
                    CardPicture(file: picture.file)
                        .frame(width: KoreLayout.target, height: KoreLayout.target)
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
                }
                NoteRow(note: note, words: words, place: place)
            }
        }
    }
}

/// What search shows before a word is typed: the notes opened last, as cards.
private struct SearchStart: View {
    let zoom: Namespace.ID
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        let lately = store.lately(NotesHomeList.recentCount)
        if !lately.notes.isEmpty {
            HomeHeading(lately.heading)
            CardColumns(items: lately.notes, content: CardItem.note) { note in
                NoteRowButton(note: note, zoom: zoom, open: open) { NoteCard(note: note) }
            }
            .padding(.horizontal, Tokens.screenMargin)
            .padding(.bottom, Tokens.space4)
        }
    }
}

/// Global search, over whatever is showing. It opens in place, on the field a
/// pull drew out (`PulledSearchField`), and gives that field back as it
/// closes, so its cover is put up and taken down with no motion of its own.
/// The field is focused, with the same ranked results and operators as All
/// notes' search, and the notes opened last, as cards, while it is empty.
/// The pages and folders the words name come first. Opening a result closes it and
/// the note or page opens; Cancel leaves the screen
/// underneath as it was (mobile/global-search-sheet.tsx).
struct GlobalSearchSheet: View {
    /// A query to start from (a `kore://search?q=` link), taken once. A
    /// binding: the cover is built before the App's state settles.
    @Binding var seed: String
    let open: (NoteSummary) -> Void
    let openPage: (SearchPage) -> Void
    let openFile: (FileRoute) -> Void
    /// Takes the cover down, once nothing of it shows.
    let closed: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var hasMemory = false
    /// The field: there from the first frame when a pull drew it out.
    @State private var fieldShown = PullSearch.shared.handsOver
    @State private var closing = false
    @State private var query = ""
    /// The last answer; nil until the first one, and while the field is empty.
    @State private var results: FoundNotes?
    /// The vault's folders, worked out once for a list of notes.
    @State private var foldersOnce = Once<Int, [FolderHit]>()
    @State private var place = ScrollPosition(edge: .top)
    /// The progress line shows under a miss only while the keyboard hides the pill.
    @State private var keyboard = KeyboardWatch()
    @FocusState private var focused: Bool
    @Namespace private var zoom

    private struct Asked: Equatable {
        let words: String
        let isReading: Bool
    }

    var body: some View {
        let typed = searchText.trimmingCharacters(in: .whitespaces)
        let found = typed.isEmpty ? nil : results
        // The first letter leaves the cards there until its answer lands.
        let notes = found?.notes ?? []
        let folders = found.map { answer in foldersOnce(store.notesVersion) { FolderHit.all(of: store.notes) }.named(by: answer.words) } ?? []
        let pages = pagesHere.named(by: found?.words ?? ""), livePages = store.pages.named(found?.words ?? "")
        let views = store.types.views(named: found?.words ?? "")
        VStack(spacing: 0) {
            HStack(spacing: Tokens.space2) {
                SearchPill(placeholder: SearchPill.anything, text: $query, focused: $focused, lit: true)
                Button("Cancel") { cancel() }
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .offset(x: arrived || reduceMotion ? 0 : Tokens.space4)
                    .opacity(arrived ? 1 : 0)
            }
            // The pulled field spans the row: its end draws in behind the
            // pill as Cancel takes its place.
            .background(PillPath(share: arrived || reduceMotion ? 0.7 : 1, anchor: 0).fill(Color(token: Tokens.surface)))
            .opacity(fieldShown ? 1 : 0)
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3)

            ScrollView {
                if !pages.isEmpty {
                    SearchPageCard(pages: pages, open: leave(for:))
                        .opacity(arrived ? 1 : 0)
                }
                LivePageRows(pages: livePages) { page in leave { openFile(.page(page)) } }
                    .padding(.top, pages.isEmpty || livePages.isEmpty ? 0 : Tokens.space4)
                    .opacity(arrived ? 1 : 0)
                    .animation(.koreFade, value: arrived)
                ViewHitCard(hits: views) { hit in leave { IntentInbox.shared.type = TypeOpening(key: hit.type.key, view: hit.view.id) } }
                    .padding(.top, views.isEmpty || (pages.isEmpty && livePages.isEmpty) ? 0 : Tokens.space4)
                    .opacity(arrived ? 1 : 0)
                SearchFolderCard(folders: folders) { folder in leave { NotificationCenter.default.post(name: .koreOpenFolder, object: folder.path) } }
                    .padding(.top, folders.isEmpty || (pages.isEmpty && livePages.isEmpty && views.isEmpty) ? 0 : Tokens.space4)
                    .opacity(arrived ? 1 : 0)
                if found == nil { SearchStart(zoom: zoom, open: leave(for:)).opacity(arrived ? 1 : 0) }
                if !(pages.isEmpty && views.isEmpty && folders.isEmpty), !notes.isEmpty {
                    SectionLabel(text: "Notes")
                        .padding(.horizontal, Tokens.sectionInset)
                        .padding(.top, Tokens.space4)
                        .opacity(arrived ? 1 : 0)
                }
                GlobalSearchRows(notes: notes, words: found?.words ?? "", zoom: zoom, arrived: arrived, typeOf: { [store] in store.types(of: $0).first }, open: leave(for:))
                    .equatable()
            }
            .scrollPosition($place)
            .scrollDismissesKeyboard(.immediately)
            .overlay { emptyState(typed: typed, answered: found != nil, found: !notes.isEmpty || !folders.isEmpty || !pages.isEmpty || !livePages.isEmpty || !views.isEmpty).opacity(arrived ? 1 : 0) }
        }
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea().opacity(arrived ? 1 : 0).animation(.koreFade, value: arrived))
        .presentationBackground(.clear)
        .onAppear {
            arrive()
            if !seed.isEmpty { query = seed; seed = "" }
            store.pages.list()
            let index = store.vault.index
            Task.detached(priority: .userInitiated) { index?.warm() }
        }
        .task { hasMemory = await MemoryStore.isSetUp(root: store.vault.root) }
        // Another `korenative://search?q=` while the sheet is open.
        .onChange(of: seed) { _, next in
            guard !next.isEmpty else { return }
            query = next
            seed = ""
            if closing { arrive() }
        }
        // Asked again once the first read ends: until then it finds what is read.
        .task(id: Asked(words: typed, isReading: !store.loaded)) {
            store.cancelSearch()
            guard !typed.isEmpty else { results = nil; return }
            // From the words changing to the first frame showing their results.
            Perf.shared.begin("search_results")
            // Straight away, as All notes' search: a newer keystroke cancels
            // this task and interrupts its query inside SQLite.
            await store.lookup(typed) { found in
                PerfBench.lap("looked_up", of: "search_results")
                // A list scrolled down goes back up to the best match.
                if results?.words != typed, place.isPositionedByUser { place.scrollTo(edge: .top) }
                results = FoundNotes(words: typed, notes: found)
                PerfBench.afterNextFrame { Perf.shared.end("search_results") }
            }
        }
    }

    /// What stands in for the rows when there are none.
    @ViewBuilder private func emptyState(typed: String, answered: Bool, found: Bool) -> some View {
        if store.loaded || store.firstReadShown != nil, !found, answered {
            // While a first read runs a miss only means "not read yet" (Tauri #975).
            let reading = store.firstReadShown
            EmptyState(title: reading == nil ? "No matches" : "No matches yet", icon: "SearchOff",
                       message: "Nothing in your vault matches “\(typed)”" + (reading == nil ? "." : " yet.")
                           + (reading.map { keyboard.visible ? "\n" + $0.label : "" } ?? ""))
        } else if store.loaded, store.notes.isEmpty, !answered {
            EmptyState(title: "No notes yet", icon: "Notes", message: "Write your first one from Notes.")
        }
    }

    private func arrive() {
        closing = false
        focused = true
        withAnimation(.koreFade) { fieldShown = true }
        withAnimation(.koreSmooth.reduced(reduceMotion)) { arrived = true }
    }

    /// The way in, back: the page returns under the field, which goes back to
    /// its row once the cover is down.
    private func cancel() { close(keepingField: PullSearch.shared.distance > 0) }

    /// The note or page opens underneath while search fades off it.
    private func leave(for note: NoteSummary) { leave { open(note) } }
    private func leave(for page: SearchPage) { leave { openPage(page) } }

    private func leave(_ open: () -> Void) {
        guard !closing else { return }
        PullSearch.shared.putBack(nil)
        open()
        close(keepingField: false)
    }

    /// The pages this vault has, as the Notes home lists them.
    private var pagesHere: [SearchPage] {
        SearchPage.all.filter { page in
            switch page {
            case .memory: hasMemory
            case .recentlyDeleted: cloud.connected || VersionsDemo.on
            default: true
            }
        }
    }

    private func close(keepingField: Bool) {
        guard !closing else { return }
        closing = true
        focused = false
        withAnimation(.koreFade) {
            arrived = false
            fieldShown = keepingField
        } completion: {
            // A search link may have come in on the way out.
            if closing { closed() }
        }
    }

    /// The words searched, operators included: this sheet has no tag
    /// suggestions row, so a typed `#tag` filters as it is.
    private var searchText: String { query }
}
