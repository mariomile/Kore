import Foundation

/// The type page's search, as Kore's table search does it
/// (collection-search.ts): a row stays when every word of the query appears,
/// ignoring case and accents, in its title or in one of its cells as shown.
/// An empty query keeps every row.
enum TypeSearch {
    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ words: [String], title: String, cells: [String]) -> Bool {
        if words.isEmpty { return true }
        let haystack = fold(([title] + cells).joined(separator: "\n"))
        return words.allSatisfy { haystack.contains($0) }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }
}
