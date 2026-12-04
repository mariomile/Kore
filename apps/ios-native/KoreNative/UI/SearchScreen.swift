import SwiftUI

/// Search, as iOS 26+ places it: its own tab, a glass button at the end of
/// the tab bar that opens straight into the field. Before typing it offers
/// the notes you touched last; while typing, the index's best matches.
struct SearchScreen: View {
    @Environment(VaultStore.self) private var store
    @Binding var path: [NoteSummary]
    @Binding var query: String
    @Namespace private var zoom

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let searching = !typed.isEmpty
        let notes = searching ? (store.searchResults ?? []) : Array(store.notes.prefix(8))
        List {
            Section {
                ForEach(notes) { note in
                    NoteRowButton(note: note, zoom: zoom) { path.append($0) }
                }
            } header: {
                // No header over the "No results" state.
                if !notes.isEmpty {
                    SectionTitle(text: !searching ? "Recent" : store.searchIsRanked ? "Best matches" : "Matching notes")
                }
            }
        }
        .koreList()
        .animation(.snappy, value: notes.map(\.id))
        .overlay {
            if searching, store.searchResults != nil, notes.isEmpty {
                EmptyState(title: "No results", symbol: "magnifyingglass", message: "Nothing in your vault matches “\(typed)”.")
            }
        }
        .navigationTitle("Search")
        .navigationDestination(for: NoteSummary.self) { note in
            NoteEditorScreen(note: note)
                // A new note replacing the open one (New Note shortcut) must get a
                // fresh editor, not the old one's text under a new path.
                .id(note.path)
                .navigationTransition(.zoom(sourceID: note.id, in: zoom))
        }
        // Always shown: with the default placement the field stayed hidden
        // under the large title until a pull, so the tab opened on no field.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search notes")
        .onChange(of: query) { _, q in store.search(q) }
    }
}
