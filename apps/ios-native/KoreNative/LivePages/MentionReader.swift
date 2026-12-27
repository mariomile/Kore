import Foundation

/// Finds, for a live page, the days some notes are mentioned on: by link or
/// by name, in the dated notes the page may read. What it read of them stays
/// in memory for as long as it does. Not for two threads at once: its door
/// asks in turn.
final class MentionReader {
    typealias Mention = LivePageDoor.Mention

    private let root: URL
    private let index: VaultIndex
    private var read: [String: ReadNote] = [:]
    private var readFor: Int?

    init(root: URL, index: VaultIndex) {
        self.root = root
        self.index = index
    }

    /// A note with a date: a daily note, or one with `date:` in its frontmatter.
    private struct Dated {
        let id: Int64
        let path: String
        let title: String
        let day: String
        let isDaily: Bool
        let stamp: String
    }

    private static let day = """
        coalesce(n.daily_date, (SELECT substr(ltrim(p.value, '["'), 1, 10) FROM note_properties p WHERE p.note_path = n.path AND p.key = 'date'
          AND ltrim(p.value, '["') GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*' LIMIT 1))
        """

    /// What one note says, kept while the page is open.
    private struct ReadNote {
        let stamp: String
        /// By the asked-for note's place in the list.
        let found: [Int: Mention]
    }

    /// The days each of `wanted` is mentioned on, by its place in the list.
    /// `hidden` are notes the page is not told of; `scope` picks those it may
    /// be told from.
    func mentions(of wanted: [LivePageDoor.Row], hidden: [LivePageDoor.Row], in scope: (sql: String, values: [SQLite.Value]), since: String, until: String, unsettled: ([String]) -> Set<String>) throws -> [Int: [Mention]] {
        let dated = try index.standing("""
            SELECT id, path, title, day, daily, mtime, size FROM (
              SELECT n.id AS id, n.path AS path, n.title AS title, \(Self.day) AS day, n.daily_date IS NOT NULL AS daily, n.mtime AS mtime, n.size AS size
              FROM notes n WHERE \(LivePageDoor.visible) AND \(scope.sql))
            WHERE day >= ? AND day <= ?
            """, scope.values + [.text(since), .text(until)]) {
            Dated(id: $0.int(0), path: $0.text(1), title: $0.text(2), day: $0.text(3), isDaily: $0.bool(4), stamp: "\($0.int(5))/\($0.int(6))")
        }
        guard !dated.isEmpty, !wanted.isEmpty else { return [:] }
        let unsettled = unsettled(dated.map(\.path))

        // The hidden come after the wanted: found, so that a first name two
        // share is nobody's, and dropped before anything leaves `read`.
        let known = wanted + hidden
        let place = Dictionary(known.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
        var names = known.enumerated().map { (name: $1.title, owner: $0) }
        for alias in try index.standing("SELECT note_path, alias FROM aliases", [], { (path: $0.text(0), name: $0.text(1)) }) {
            if let owner = place[alias.path] { names.append((alias.name, owner)) }
        }
        var finder = NameFinder()
        for (name, owner) in names { finder.learn(name, owner: owner) }

        // What was read answers again only while the same names are looked for.
        var hasher = Hasher()
        hasher.combine(wanted.count)
        for (name, owner) in names { hasher.combine(name); hasher.combine(owner) }
        let asked = hasher.finalize()
        if readFor != asked { (read, readFor) = ([:], asked) }

        var links: [String: [(owner: Int, at: Int)]] = [:]
        for link in try index.standing("SELECT target_path, source_path, pos_from FROM backlinks", [], { (to: $0.text(0), from: $0.text(1), at: Int($0.int(2))) }) {
            if let owner = place[link.to] { links[link.from, default: []].append((owner, link.at)) }
        }
        let named = try holding(names.filter { $0.owner < wanted.count }.map(\.name))
        let candidates = dated.filter { (links[$0.path] != nil || named.contains($0.id)) && !unsettled.contains($0.path) }

        let unread = candidates.filter { read[$0.path]?.stamp != $0.stamp }
        var fresh = [ReadNote?](repeating: nil, count: unread.count)
        fresh.withUnsafeMutableBufferPointer { buffer in
            let buffer = buffer
            DispatchQueue.concurrentPerform(iterations: unread.count) { at in
                autoreleasepool { buffer[at] = self.read(unread[at], finder: finder, links: links[unread[at].path] ?? [], wanted: wanted.count) }
            }
        }
        for (note, result) in zip(unread, fresh) { read[note.path] = result }

        var found: [Int: [String: Mention]] = [:]
        for note in candidates {
            for (owner, mention) in read[note.path]?.found ?? [:] where wanted[owner].path != note.path {
                let known = found[owner]?[note.day]
                if known.map({ Self.isBetter(mention, than: $0) }) ?? true { found[owner, default: [:]][note.day] = mention }
            }
        }
        return found.mapValues { $0.values.sorted { $0.day < $1.day } }
    }

    /// Of two notes of one day: the one with words to quote, then the meeting's
    /// own over the daily note, then by path so the answer never flickers.
    private static func isBetter(_ a: Mention, than b: Mention) -> Bool {
        func rank(_ mention: Mention) -> Int { (mention.place == .sentence ? 0 : 2) + (mention.daily ? 1 : 0) }
        return rank(a) == rank(b) ? a.note < b.note : rank(a) < rank(b)
    }

    /// The notes whose words hold one of `names` whole, by full-text search:
    /// the few that are worth opening.
    private func holding(_ names: [String]) throws -> Set<Int64> {
        var found: Set<Int64> = []
        let phrases = names.map { NameFinder.words($0).map(\.key).joined(separator: " ") }.filter { $0.contains(" ") }.map { "\"\($0)\"" }
        for start in stride(from: 0, to: phrases.count, by: 100) {
            let some = phrases[start..<min(start + 100, phrases.count)].joined(separator: " OR ")
            found.formUnion(try index.standing("SELECT rowid FROM search_fts WHERE search_fts MATCH ?", [.text(some)]) { $0.int(0) })
        }
        return found
    }

    private func read(_ note: Dated, finder: NameFinder, links: [(owner: Int, at: Int)], wanted: Int) -> ReadNote? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(note.path)) else { return nil }
        let source = String(decoding: data, as: UTF8.self)
        let frontmatter = NoteFrontmatter(source)
        // It may have been made private since the index read it.
        guard !frontmatter.isPrivate else { return nil }
        let units = Array(source.utf16)
        let sentences = NoteSentences.read(units, from: frontmatter.bodyOffset)
        let words = sentences.map { NameFinder.words($0.text) }

        func mention(_ place: Mention.Place, _ text: String, _ at: Int) -> Mention {
            Mention(day: note.day, note: note.path, title: note.title, daily: note.isDaily, place: place, text: Self.clipped(text), at: at)
        }
        var found: [Int: Mention] = [:]
        func add(_ owner: Int, _ place: Mention.Place, _ text: String, _ at: Int) {
            if found[owner] == nil || (found[owner]?.place != .sentence && place == .sentence) { found[owner] = mention(place, text, at) }
        }
        for (sentence, words) in zip(sentences, words) {
            let linked = links.filter { $0.at >= sentence.from && $0.at < sentence.to }.map(\.owner)
            for owner in linked + finder.owners(in: words) { add(owner, sentence.isHeading ? .heading : .sentence, sentence.text, sentence.from) }
        }
        for owner in finder.owners(in: NameFinder.words(note.title)) { add(owner, .title, note.title, 0) }
        for property in frontmatter.properties {
            for owner in finder.owners(in: NameFinder.words(property.value)) { add(owner, .property, "", 0) }
        }
        for link in links where link.at < frontmatter.bodyOffset { add(link.owner, .property, "", 0) }

        // A note about someone ("Call with Ada Ferri") goes on with the first
        // name alone. Trusted only there.
        for (owner, known) in found where known.place != .sentence {
            guard let at = words.indices.first(where: { !sentences[$0].isHeading && finder.isFirstName(of: owner, in: words[$0]) }) else { continue }
            add(owner, .sentence, sentences[at].text, sentences[at].from)
        }
        return ReadNote(stamp: note.stamp, found: found.filter { $0.key < wanted })
    }

    private static let sentenceLimit = 400

    private static func clipped(_ text: String) -> String {
        text.count <= sentenceLimit ? text : text.prefix(sentenceLimit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
