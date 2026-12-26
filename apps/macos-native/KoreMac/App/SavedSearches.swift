import Foundation

/// One saved search: the query as typed, filter tokens and all, which is also
/// how it reads in the palette (`#book is:pinned` says more than a name would).
struct SavedSearch: Codable, Equatable, Hashable, Identifiable {
    let id: String
    let query: String
}

/// The palette's saved searches (Tauri's `savedSearches` setting, the same
/// shape), one list for every vault: a query is a way of working, not content.
enum SavedSearches {
    static let key = "kore.mac.savedSearches"

    /// A damaged entry is dropped, the others load.
    static func load(_ defaults: UserDefaults = .standard) -> [SavedSearch] {
        struct Entry: Decodable {
            let search: SavedSearch?
            init(from decoder: Decoder) throws { search = try? SavedSearch(from: decoder) }
        }
        guard let data = defaults.data(forKey: key), let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries.compactMap(\.search).filter { !$0.id.isEmpty && !$0.query.isEmpty }
    }

    static func store(_ list: [SavedSearch], in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
    }

    /// Whether the palette offers to save `query`: plain words are a jump to a
    /// note, not a view worth keeping, and a saved one is there already.
    static func offers(_ query: String, saved list: [SavedSearch]) -> Bool {
        ParsedSearchQuery.parse(query).filtered && !list.contains { $0.query == query }
    }
}
