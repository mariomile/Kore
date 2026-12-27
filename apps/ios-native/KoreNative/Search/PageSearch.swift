import Foundation

/// A page of the app that search can open by name.
protocol NamedPage {
    var title: String { get }
    /// Other words people look for it with, lowercase.
    var keywords: [String] { get }
}

extension Sequence where Element: NamedPage {
    /// The pages `words` name, best first: the name begins with the words,
    /// then a word of it, then a keyword. Three at most, so the notes a
    /// search finds stay in sight under them.
    func named(by words: String) -> [Element] {
        let words = words.lowercased()
        guard !words.isEmpty else { return [] }
        func rank(_ page: Element) -> Int? {
            let title = page.title.lowercased()
            if title.hasPrefix(words) { return 0 }
            if title.contains(" " + words) { return 1 }
            return page.keywords.contains { $0.hasPrefix(words) } ? 2 : nil
        }
        let ranked = map { (page: $0, rank: rank($0)) }
        return Array((0...2).flatMap { wanted in ranked.filter { $0.rank == wanted }.map(\.page) }.prefix(3))
    }
}
