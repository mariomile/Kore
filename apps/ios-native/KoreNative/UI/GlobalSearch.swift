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
        let firstScreen = notes.prefix(10).map(\.id)
        LazyVStack(spacing: 0) {
            ForEach(notes) { note in
                let turn = Double(firstScreen.firstIndex(of: note.id) ?? firstScreen.count)
                NoteRowButton(note: note, zoom: zoom, open: { note in
                    // The note opens on the words that found it.
                    IntentInbox.shared.anchor = words.isEmpty ? nil : NoteAnchor(path: note.path, target: words, find: true)
                    open(note)
                }, swipe: true) { NoteRow(note: note, highlight: words, place: NotePlace.line(path: note.path, typeName: typeOf(note.path)?.name) ?? "") }
                .opacity(arrived ? 1 : 0)
                .offset(y: arrived || reduceMotion ? 0 : Tokens.space3)
                .animation(arrived && !reduceMotion ? .koreSmooth.delay(0.06 + turn * 0.016) : .koreFade, value: arrived)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space4)
    }
}

/// Global search, over whatever is showing. It opens in place, on the field a
/// pull drew out (`PulledSearchField`), and gives that field back as it
/// closes, so its cover is put up and taken down with no motion of its own.
/// The field is focused, with the same ranked results and operators as All
/// notes' search, and the notes changed last (pinned on top) while it is
/// empty. Opening a result closes it and the note opens; Cancel leaves the screen
/// underneath as it was (mobile/global-search-sheet.tsx).
struct GlobalSearchSheet: View {
    /// A query to start from (a `kore://search?q=` link), taken once. A
    /// binding: the cover is built before the App's state settles.
    @Binding var seed: String
    let open: (NoteSummary) -> Void
    /// Takes the cover down, once nothing of it shows.
    let closed: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var query = ""
    @State private var results: Found?
    /// The progress line shows under a miss only while the keyboard hides the pill.
    @State private var keyboard = KeyboardWatch()
    @FocusState private var focused: Bool
    @Namespace private var zoom

    /// The notes found and the words that found them, set together: the rows
    /// mark the words their results came from, so a keystroke redraws the
    /// list once, when its results arrive.
    private struct Found {
        var words: String
        var notes: [NoteSummary]
    }

    private struct Asked: Equatable {
        let words: String
        let isReading: Bool
    }

    var body: some View {
        let typed = searchText.trimmingCharacters(in: .whitespaces)
        let notes = typed.isEmpty ? store.notes.filter(\.pinned) + store.notes.filter { !$0.pinned } : (results?.notes ?? [])
        VStack(spacing: 0) {
            HStack(spacing: Tokens.space2) {
                SearchPill(placeholder: "Search anything…", text: $query, focused: $focused)
                Button("Cancel") { cancel() }
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .offset(x: arrived || reduceMotion ? 0 : Tokens.space4)
            }
            // The pulled field spans the row: its end draws in behind the
            // pill as Cancel takes its place.
            .background(PillPath(share: arrived || reduceMotion ? 0.7 : 1, anchor: 0).fill(Color(token: Tokens.surface)))
            .opacity(arrived ? 1 : 0)
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3)

            ScrollView {
                GlobalSearchRows(notes: notes, words: typed.isEmpty ? "" : results?.words ?? "", zoom: zoom, arrived: arrived, typeOf: { [store] in store.types(of: $0).first }, open: leave(for:))
                    .equatable()
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay { emptyState(typed: typed, found: !notes.isEmpty).opacity(arrived ? 1 : 0) }
        }
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea().opacity(arrived ? 1 : 0).animation(.koreFade, value: arrived))
        .presentationBackground(.clear)
        .onAppear {
            withAnimation(.koreSmooth.reduced(reduceMotion)) { arrived = true }
            if !seed.isEmpty { query = seed; seed = "" }
            focused = true
            let index = store.vault.index
            Task.detached(priority: .userInitiated) { index?.warm() }
        }
        // Another `korenative://search?q=` while the sheet is open.
        .onChange(of: seed) { _, next in
            if !next.isEmpty { query = next; seed = "" }
        }
        // Asked again once the first read ends: until then it finds what is read.
        .task(id: Asked(words: typed, isReading: !store.loaded)) {
            store.cancelSearch()
            guard !typed.isEmpty else { results = nil; return }
            // From the words changing to the first frame showing their results.
            Perf.shared.begin("search_results")
            // Straight away, as All notes' search: a newer keystroke cancels
            // this task and interrupts its query inside SQLite.
            let found = await store.lookup(typed)
            guard !Task.isCancelled else { return }
            PerfBench.lap("looked_up", of: "search_results")
            results = Found(words: typed, notes: found)
            PerfBench.afterNextFrame { Perf.shared.end("search_results") }
        }
    }

    /// What stands in for the rows when there are none.
    @ViewBuilder private func emptyState(typed: String, found: Bool) -> some View {
        if store.loaded || store.firstReadShown != nil, !found, !typed.isEmpty, results != nil {
            // While a first read runs a miss only means "not read yet" (Tauri #975).
            let reading = store.firstReadShown
            EmptyState(title: reading == nil ? "No matches" : "No matches yet", icon: "SearchOff",
                       message: "Nothing in your vault matches “\(typed)”" + (reading == nil ? "." : " yet.")
                           + (reading.map { keyboard.visible ? "\n" + $0.label : "" } ?? ""))
        } else if store.loaded, !found, typed.isEmpty {
            EmptyState(title: "No notes yet", icon: "Notes", message: "Tap + to write your first one.")
        }
    }

    /// The way in, back: the page returns under the field, then the field
    /// gives its row back.
    private func cancel() {
        PullSearch.shared.pullOut(nil)
        fadeOut { PullSearch.shared.putBack(.koreSnappy.reduced(reduceMotion)) }
    }

    /// The note opens underneath while search fades off it.
    private func leave(for note: NoteSummary) {
        PullSearch.shared.putBack(nil)
        open(note)
        fadeOut {}
    }

    private func fadeOut(then done: @escaping () -> Void) {
        focused = false
        withAnimation(.koreFade) { arrived = false } completion: {
            closed()
            done()
        }
    }

    /// The words searched, operators included: this sheet has no tag
    /// suggestions row, so a typed `#tag` filters as it is.
    private var searchText: String { query }
}
