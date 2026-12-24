import Foundation

/// A note that links to another one, with the words around the link.
struct Backlink: Identifiable, Hashable, Sendable {
    let note: NoteSummary
    let context: String
    /// How many times the source links here (the "Sort by number of mentions" key).
    var mentions = 1
    /// A daily source's day, else when it changed (the "Sort by date" key).
    var date = Date.distantPast
    var id: String { note.id }
}

/// How the incoming backlinks are ordered (core's backlink-sort.ts), kept
/// as `field-direction`: Mac and iPhone label the rows alike.
enum BacklinkSort {
    enum Field: String, CaseIterable { case title, date, mentions
        var label: String {
            switch self {
            case .title: "Sort alphabetically"
            case .date: "Sort by date"
            case .mentions: "Sort by number of mentions"
            }
        }
        /// Each field's natural first direction: A to Z, newest first, most mentioned first.
        var ascending: Bool { self == .title }
    }
    static let initial = "date-desc"

    static func parts(_ sort: String) -> (field: Field, ascending: Bool) {
        let bits = sort.split(separator: "-")
        let field = bits.first.flatMap { Field(rawValue: String($0)) } ?? .date
        return (field, bits.count > 1 ? bits[1] == "asc" : field.ascending)
    }

    /// The sort after picking `field`: the active one flips, another starts in its natural direction.
    static func pick(_ current: String, _ field: Field) -> String {
        let active = parts(current)
        let ascending = active.field == field ? !active.ascending : field.ascending
        return "\(field.rawValue)-\(ascending ? "asc" : "desc")"
    }

    static func sorted(_ links: [Backlink], by sort: String) -> [Backlink] {
        let (field, ascending) = parts(sort)
        return links.sorted { a, b in
            let order: ComparisonResult
            switch field {
            case .title: order = a.note.title.localizedStandardCompare(b.note.title)
            case .date: order = a.date == b.date ? .orderedSame : (a.date < b.date ? .orderedAscending : .orderedDescending)
            case .mentions: order = a.mentions == b.mentions ? .orderedSame : (a.mentions < b.mentions ? .orderedAscending : .orderedDescending)
            }
            // Ties by path, as core's keyset does.
            if order == .orderedSame { return a.note.path < b.note.path }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }
}

/// One tag of the vault and how many notes carry it.
struct TagCount: Identifiable, Hashable, Sendable {
    let tag: String
    let count: Int
    var id: String { tag }

    /// `a/b/c`, and the tags it is nested under: `a`, `a/b`.
    static func prefixes(_ key: String) -> [String] {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
        return (1...parts.count).map { parts.prefix($0).joined(separator: "/") }
    }
}

extension NoteSummary {
    /// What a row of `notes n` must select, first, to be read as a summary.
    static let columns = "n.path, n.title, n.preview, n.mtime, n.is_pinned, n.pinned_order"

    init(_ row: SQLite.Row) {
        let path = row.text(0)
        self.init(path: path, title: row.text(1), preview: row.text(2), modified: Date(milliseconds: row.int(3)), folder: Vault.folder(of: path), pinned: row.bool(4), pinOrder: row.real(5))
    }
}

extension [NoteSummary] {
    /// The pinned notes as every shelf lists them (getPinnedNotes): the ones
    /// put in order first, then the rest by title, so an edit moves none.
    var pinnedInOrder: [NoteSummary] {
        filter(\.pinned)
            .map { (note: $0, order: $0.pinOrder ?? .infinity, title: TextRules.fold($0.title)) }
            .sorted { ($0.order, $0.title, $0.note.path) < ($1.order, $1.title, $1.note.path) }
            .map(\.note)
    }
}

/// A note whose file holds a sync's conflict markers.
struct ConflictedNote: Identifiable, Equatable, Sendable {
    let path: String
    let title: String
    var id: String { path }
}

extension Vault {
    /// Every note that needs review, by path (`getConflictedNotes`).
    func conflictedNotes() -> [ConflictedNote] {
        index?.rows("SELECT path, title FROM notes WHERE has_conflict = 1 ORDER BY path") { ConflictedNote(path: $0.text(0), title: $0.text(1)) } ?? []
    }

    /// Files that claim one frontmatter `id`: one note renamed differently on
    /// two devices, now two files (Tauri's getDuplicateNoteIds, a sync fork).
    /// Merging them is the user's call, never automatic.
    func duplicateNoteIds() -> [DuplicateNoteID] {
        let rows = index?.rows("""
            SELECT note_id, path FROM notes
            WHERE note_id IN (SELECT note_id FROM notes WHERE note_id IS NOT NULL GROUP BY note_id HAVING count(*) > 1)
            ORDER BY note_id, path
            """) { (id: $0.text(0), path: $0.text(1)) } ?? []
        return Dictionary(grouping: rows, by: \.id).map { DuplicateNoteID(id: $0.key, paths: $0.value.map(\.path)) }.sorted { $0.id < $1.id }
    }
}

/// One frontmatter `id` that more than one file claims.
struct DuplicateNoteID: Identifiable, Equatable, Sendable {
    let id: String
    let paths: [String]
}

extension Date {
    /// A time as the index keeps it.
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
}

/// The vault as a graph: who links here, which tags exist. All of it is the
/// index's; a widget or the share sheet, which have none, get no answer.
extension Vault {
    var index: VaultIndex? { VaultIndex.shared(for: root) }

    // MARK: Backlinks

    /// Every note that links to `path`, by any of the names Kore resolves to
    /// it, newest first (a daily note by its day).
    func backlinks(to path: String, waits: Bool = true) -> [Backlink] {
        let found = index?.rows("""
            SELECT \(NoteSummary.columns), min(b.pos_from), count(*),
              coalesce(strftime('%s', n.daily_date) * 1000, n.mtime) AS recency
            FROM backlinks b JOIN notes n ON n.path = b.source_path
            WHERE b.target_path = ? GROUP BY n.path ORDER BY recency DESC, n.path
            """, [.path(path)], waits: waits) { row in
            (note: NoteSummary(row), offset: Int(row.int(6)), mentions: Int(row.int(7)), date: Date(milliseconds: row.int(8)))
        }
        return (found ?? []).map { Backlink(note: $0.note, context: line(at: $0.offset, in: $0.note.path), mentions: $0.mentions, date: $0.date) }
    }

    /// The notes linking to `path`: waits for the index, so off the main thread.
    func linkSources(of path: String) -> [String] {
        index?.rows("SELECT DISTINCT source_path FROM backlinks WHERE target_path = ?", [.path(path)]) { $0.text(0) } ?? []
    }

    /// The line at a UTF-16 offset, as written: the snippet draws its task
    /// marker and metadata as chips.
    private func line(at offset: Int, in path: String) -> String {
        guard let data = try? Data(contentsOf: url(for: path)) else { return "" }
        let text = String(decoding: data, as: UTF8.self) as NSString
        guard offset < text.length else { return "" }
        let line = text.substring(with: text.lineRange(for: NSRange(location: offset, length: 0)))
        return Self.quote(InlineEmbeds.reading(line).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The start of a long line: cut between words, never inside a link.
    static func quote(_ line: String, limit: Int = 240) -> String {
        guard line.count > limit else { return line }
        var start = line.prefix(limit)
        if let open = start.range(of: "[[", options: .backwards), open.lowerBound > start.startIndex, !start[open.upperBound...].contains("]]") {
            start = start[..<open.lowerBound]
        } else if let space = start.lastIndex(of: " ") {
            start = start[..<space]
        }
        return start.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The notes `path` links to.
    func outgoingLinks(of path: String) -> Set<String> {
        Set(index?.rows("SELECT DISTINCT target_path FROM backlinks WHERE source_path = ?", [.path(path)]) { $0.text(0) } ?? [])
    }

    /// Every note's outgoing links, in the order they are written.
    func outgoingLinks() -> [String: [String]] {
        var links: [String: [String]] = [:]
        for (source, target) in index?.rows("SELECT source_path, target_path FROM backlinks GROUP BY 1, 2 ORDER BY min(pos_from)", [], { ($0.text(0), $0.text(1)) }) ?? [] {
            links[source, default: []].append(target)
        }
        return links
    }

    // MARK: Private notes

    /// The notes no other note's page may name: private ones, and those not
    /// read yet, which may be. Nil when the index cannot say, so a caller
    /// shows nothing rather than one of them. Off the main thread.
    func privatePaths() -> Set<String>? {
        guard let index else { return nil }
        return (try? index.current("SELECT path FROM notes WHERE is_private = 1 OR size < 0") { $0.text(0) }).map(Set.init)
    }

    // MARK: Tags

    /// Every tag with its note count, most used first. `members`: the notes
    /// that are the tag or one nested under it (Kore's tag list and Types
    /// counts); false counts each tag's mentions too, for `#` suggestions.
    func tags(members: Bool = true, excludingPrivate: Bool = false) -> [TagCount] {
        // A note that could not be read yet may be private too.
        let visible = excludingPrivate ? " AND n.is_private = 0 AND n.size >= 0" : ""
        let wanted = (members ? "n.kind = 'note' AND t.member = 1" : "n.kind != 'template'") + visible
        let rows = index?.rows("SELECT t.note_path, t.tag, t.tag_key FROM tags t JOIN notes n ON n.path = t.note_path WHERE \(wanted)", [], {
            (path: $0.text(0), tag: $0.text(1), key: $0.text(2))
        }) ?? []
        let walk = Self.tagWalk(rows, nested: members)
        return walk.used.map { TagCount(tag: walk.names[$0] ?? $0, count: walk.notes[$0]?.count ?? 0) }.sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
    }

    /// Every tag and every prefix it is nested under, each with the notes
    /// that are it or a tag below it: the sidebar's tag tree (TagTree.swift).
    func tagTree(excludingPrivate: Bool = false) -> [TagNode] {
        let visible = excludingPrivate ? " AND n.is_private = 0 AND n.size >= 0" : ""
        let rows = index?.rows("SELECT t.note_path, t.tag, t.tag_key FROM tags t JOIN notes n ON n.path = t.note_path WHERE n.kind = 'note' AND t.member = 1\(visible)", [], {
            (path: $0.text(0), tag: $0.text(1), key: $0.text(2))
        }) ?? []
        let walk = Self.tagWalk(rows, nested: true)
        return TagNode.tree(walk.notes.map { key, notes in
            TagNode.Row(key: key, tag: walk.names[key] ?? key, count: notes.count, direct: walk.used.contains(key))
        })
    }

    /// The tags used, each tag's (and with `nested` each prefix's) display
    /// name and the notes under it.
    private static func tagWalk(_ rows: [(path: String, tag: String, key: String)], nested: Bool)
        -> (used: Set<String>, names: [String: String], notes: [String: Set<String>]) {
        var used: Set<String> = []
        var names: [String: String] = [:]
        var notes: [String: Set<String>] = [:]
        for row in rows {
            used.insert(row.key)
            for (key, tag) in nested ? Array(zip(TagCount.prefixes(row.key), TagCount.prefixes(row.tag))) : [(row.key, row.tag)] {
                names[key] = min(names[key] ?? tag, tag)
                notes[key, default: []].insert(row.path)
            }
        }
        return (used, names, notes)
    }

    /// The tags each note carries or mentions, as it writes them.
    func tagsByNote() -> [String: [String]] {
        grouped("SELECT note_path, tag FROM tags ORDER BY rowid")
    }

    /// What each note is: its member tags, folded, frontmatter's first.
    func memberTags() -> [String: [String]] {
        grouped("SELECT t.note_path, t.tag_key FROM tags t JOIN notes n ON n.path = t.note_path WHERE t.member = 1 AND n.kind = 'note' ORDER BY t.rowid")
    }

    private func grouped(_ sql: String) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for (path, tag) in index?.rows(sql, [], { ($0.text(0), $0.text(1)) }) ?? [] { found[path, default: []].append(tag) }
        return found
    }

    /// The notes that are `tag` or a tag nested under it (`work` takes
    /// `work/deep`), newest first.
    func notes(tagged tag: String) -> [NoteSummary] {
        let key = TagMembership.fold(tag.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
        return index?.rows("""
            SELECT \(NoteSummary.columns) FROM notes n
            WHERE n.kind IN ('note', 'daily') AND EXISTS (SELECT 1 FROM tags t WHERE t.note_path = n.path AND t.member = 1
              AND (t.tag_key = ?1 OR (t.tag_key >= ?1 || '/' AND t.tag_key < ?1 || '0')))
            ORDER BY n.mtime DESC, n.path
            """, [.text(key)]) { NoteSummary($0) } ?? []
    }

    // MARK: Pin

    /// Pins or unpins a note the way Kore stores it: `pinned: true` in the
    /// note's frontmatter, so the Mac app and its index agree. Returns the
    /// new file text.
    func setPinned(_ pinned: Bool, path: String) throws -> String {
        let text = try read(path)
        let next = NoteText.settingFrontmatter(text, key: "pinned", value: pinned ? "true" : nil)
        try next.write(to: url(for: path), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: path))
        return next
    }
}
