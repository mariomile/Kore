import Foundation

/// The vault as its map reads it: the notes and which of them are linked,
/// from the index, so no file is opened.
struct VaultLinks: Equatable, Sendable {
    struct Note: Equatable, Sendable {
        let path: String
        let title: String
        /// The first two folders of the path: deeper ones are a note's own.
        let folder: String
        /// The first tag the note carries, folded: the colour it has on the map.
        var tag: String?
        var isDay = false
        var isPrivate = false
    }

    /// Two linked notes by their place in `notes`, the first before the second.
    struct Link: Hashable, Sendable {
        let first: Int, second: Int

        init(_ one: Int, _ other: Int) { (first, second) = one < other ? (one, other) : (other, one) }
    }

    let notes: [Note]
    /// Each pair once, however many times the two name each other.
    let links: [Link]

    init(notes: [Note], links: [Link]) {
        self.notes = notes
        self.links = Set(links).filter { $0.first != $0.second }.sorted { ($0.first, $0.second) < ($1.first, $1.second) }
    }
}

extension VaultLinks.Note {
    init(path: String, title: String, tag: String? = nil, isDay: Bool = false, isPrivate: Bool = false) {
        let folders = path.split(separator: "/").dropLast().prefix(2)
        self.init(path: path, title: title, folder: folders.joined(separator: "/"), tag: tag, isDay: isDay, isPrivate: isPrivate)
    }
}

extension Vault {
    /// The notes of the vault, with the days when `daily`, and their links.
    /// Nil when the index can't be read. Waits for it, so off the main thread.
    func links(daily: Bool) -> VaultLinks? {
        guard let index else { return nil }
        let kinds = daily ? "('note', 'daily')" : "('note')"
        guard let notes = try? index.current("""
            SELECT n.path, n.title, n.kind, n.is_private = 1 OR n.size < 0,
              (SELECT t.tag_key FROM tags t WHERE t.note_path = n.path AND t.member = 1 ORDER BY t.rowid LIMIT 1)
            FROM notes n WHERE n.kind IN \(kinds) ORDER BY n.path
            """, [], {
                let title = $0.text(1), isDay = $0.text(2) == IndexedNote.Kind.daily.rawValue
                return VaultLinks.Note(path: $0.text(0), title: isDay ? NoteSummary.dayTitle(title) : title, tag: $0.optional(4), isDay: isDay, isPrivate: $0.bool(3))
            }) else { return nil }
        let places = Dictionary(notes.indices.map { (notes[$0].path, $0) }, uniquingKeysWith: { first, _ in first })
        let links = index.rows("SELECT DISTINCT source_path, target_path FROM backlinks") { row -> VaultLinks.Link? in
            guard let source = places[row.text(0)], let target = places[row.text(1)] else { return nil }
            return VaultLinks.Link(source, target)
        }
        return VaultLinks(notes: notes, links: links.compactMap { $0 })
    }

    /// The notes most other notes link to, and how many do. Waits for the
    /// index, so off the main thread.
    func mostLinked(_ limit: Int) -> [(path: String, title: String, links: Int)] {
        index?.rows("""
            SELECT n.path, n.title, count(DISTINCT b.source_path) FROM backlinks b
            JOIN notes n ON n.path = b.target_path JOIN notes s ON s.path = b.source_path
            WHERE n.kind = 'note' AND s.kind = 'note' AND n.path != s.path
            GROUP BY n.path ORDER BY 3 DESC, n.title LIMIT ?
            """, [.int(Int64(limit))]) { ($0.text(0), $0.text(1), Int($0.int(2))) } ?? []
    }
}
