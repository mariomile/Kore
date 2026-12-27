import Foundation

/// A note seen from another one it is linked with.
struct LinkedNote: Identifiable, Hashable, Sendable {
    let note: NoteSummary
    /// The note's type (`type/meeting` is `meeting`); nil for a plain note.
    let type: String?
    let isDaily: Bool
    /// `private: true`, or a file that could not be read yet, which may be.
    let isPrivate: Bool
    /// Another note took its place.
    let isReplaced: Bool
    var id: String { note.path }
}

private extension LinkedNote {
    /// What a row of `notes n` must select, first, to be read as one.
    static let columns = """
        \(NoteSummary.columns), (SELECT t.tag_key FROM tags t WHERE t.note_path = n.path AND t.member = 1 AND t.tag_key LIKE 'type/_%' ORDER BY t.rowid LIMIT 1),
          n.kind, n.is_private = 1 OR n.size < 0
        """

    init(_ row: SQLite.Row, replaced: Set<String>) {
        let note = NoteSummary(row)
        self.init(note: note, type: row.optional(6).map { String($0.dropFirst("type/".count)) },
                  isDaily: row.text(7) == IndexedNote.Kind.daily.rawValue, isPrivate: row.bool(8), isReplaced: replaced.contains(note.path))
    }
}

/// A `[[link]]` in a note to one that isn't there yet.
struct MissingLink: Hashable, Sendable {
    /// The target as written.
    let target: String
    /// The property it is a value of; nil for a link in the text.
    let relation: String?
}

/// A name the vault's notes link and no note has.
struct MissingName: Hashable, Sendable {
    let name: String
    /// How many notes link it.
    let links: Int
}

/// A note with every link from it and to it: what the Graph draws around it,
/// and what the notes to follow are picked from.
struct Surroundings: Sendable {
    let center: LinkedNote
    /// The notes at the other end of `edges`, by path.
    let notes: [String: LinkedNote]
    /// The links from the note, in the order they are written, then those to it.
    let edges: [NoteEdge]
    let missing: [MissingLink]
}

extension Vault {
    /// The links around the note at `path`; nil when the index has no such
    /// note. A link repeated under one relation counts once. Waits for the
    /// index, so off the main thread.
    func surroundings(of path: String) -> Surroundings? {
        guard let index else { return nil }
        let replaced = replacedPaths()
        func linked(_ row: SQLite.Row) -> LinkedNote { LinkedNote(row, replaced: replaced) }
        let columns = LinkedNote.columns
        guard let center = linkedNote(path, replaced: replaced) else { return nil }

        var notes: [String: LinkedNote] = [:]
        var edges: [NoteEdge] = []
        var seen = Set<NoteEdge>()
        func read(_ sql: String, _ edge: (_ other: String, _ relation: String?) -> NoteEdge) {
            for (note, relation) in index.rows(sql, [.path(center.id)], { (linked($0), $0.optional(9)) }) where note.id != center.id {
                notes[note.id] = note
                let edge = edge(note.id, relation)
                if seen.insert(edge).inserted { edges.append(edge) }
            }
        }
        read("SELECT \(columns), b.relation FROM backlinks b JOIN notes n ON n.path = b.target_path WHERE b.source_path = ? ORDER BY b.pos_from") {
            NoteEdge(from: center.id, to: $0, relation: $1)
        }
        read("SELECT \(columns), b.relation FROM backlinks b JOIN notes n ON n.path = b.source_path WHERE b.target_path = ? ORDER BY n.path, b.pos_from") {
            NoteEdge(from: $0, to: center.id, relation: $1)
        }
        return Surroundings(center: center, notes: notes, edges: edges, missing: missingLinks(in: center.id))
    }

    /// The note at `path` as a list of links shows it.
    func linkedNote(_ path: String) -> LinkedNote? { linkedNote(path, replaced: []) }

    private func linkedNote(_ path: String, replaced: Set<String>) -> LinkedNote? {
        index?.rows("SELECT \(LinkedNote.columns) FROM notes n WHERE n.path = ?", [.path(path)]) { LinkedNote($0, replaced: replaced) }.first
    }

    /// The notes linked with each of `paths` either way, newest first: a
    /// second step from a note. Waits for the index, so off the main thread.
    func linkedNotes(with paths: [String]) -> [String: [LinkedNote]] {
        guard let index else { return [:] }
        return Dictionary(Set(paths).map { path in
            (path, index.rows("""
                SELECT \(LinkedNote.columns) FROM notes n
                WHERE n.path != ?1 AND n.path IN (SELECT target_path FROM backlinks WHERE source_path = ?1 UNION SELECT source_path FROM backlinks WHERE target_path = ?1)
                ORDER BY n.mtime DESC, n.path
                """, [.path(path)]) { LinkedNote($0, replaced: []) })
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The notes worth reading after the one at `path`, best first: what comes
    /// with each note an agent reads. A private note is never named unless
    /// `allowPrivate`, for a model on the device.
    func notesToFollow(from path: String, allowPrivate: Bool) -> [FollowNotes.Pick] {
        guard let around = surroundings(of: path) else { return [] }
        let offered = around.notes.values.filter { allowPrivate || !$0.isPrivate }.map {
            FollowNotes.Note(path: $0.id, type: $0.type, updated: Int64($0.note.modified.timeIntervalSince1970 * 1000),
                             isDaily: $0.isDaily, isReplaced: $0.isReplaced)
        }
        return FollowNotes.around(around.center.id, notes: offered, edges: around.edges)
    }

    /// The names of the vault's relations as written, most used first: those
    /// another note can be added to, so none that Kore keeps for itself.
    func relationCounts() -> [(name: String, count: Int)] {
        let rows = index?.rows("SELECT relation, count(*) FROM links WHERE relation IS NOT NULL GROUP BY relation ORDER BY count(*) DESC, relation") {
            (name: $0.text(0), count: Int($0.int(1)))
        } ?? []
        // One name written two ways is one relation, spelled as it mostly is.
        return rows.filter { !RelationEdit.isReserved($0.name) }
            .grouped { Relation.key($0.name) }
            .map { (name: $0[0].name, count: $0.reduce(0) { $0 + $1.count }) }
            .sorted { $0.count > $1.count }
    }

    /// The notes another one took the place of: named by a `supersedes`, with
    /// a `superseded_by` of their own, or `status: superseded`.
    private func replacedPaths() -> Set<String> {
        guard let index else { return [] }
        let names = index.rows("SELECT DISTINCT relation FROM links WHERE relation IS NOT NULL") { $0.text(0) }
        var found = Set(index.rows("SELECT note_path FROM note_properties WHERE key = 'status' AND lower(value) = 'superseded'") { $0.text(0) })
        for name in names where Relation.replaces(name) {
            found.formUnion(index.rows("SELECT target_path FROM backlinks WHERE relation = ? AND source_path != target_path", [.text(name)]) { $0.text(0) })
        }
        for name in names where Relation.isReplacedBy(name) {
            found.formUnion(index.rows("SELECT source_path FROM backlinks WHERE relation = ? AND source_path != target_path", [.text(name)]) { $0.text(0) })
        }
        return found
    }

    /// The links of a note that no note answers to. A day without its note is
    /// not one: every day is there to open.
    private func missingLinks(in path: String) -> [MissingLink] {
        let open = index?.rows("""
            SELECT l.pos_from, l.relation FROM links l WHERE l.source_path = ?1 AND \(Self.isOpen) ORDER BY l.pos_from
            """, [.path(path)]) { (from: Int($0.int(0)), relation: $0.optional(1)) } ?? []
        guard !open.isEmpty, let text = try? read(path) as NSString else { return [] }
        var seen = Set<MissingLink>()
        return open.compactMap { link in
            guard let target = Self.target(at: link.from, in: text), Self.isNoteName(target) else { return nil }
            let missing = MissingLink(target: target, relation: link.relation)
            return seen.insert(missing).inserted ? missing : nil
        }
    }

    /// The names linked and not written yet, most linked first, and how many
    /// there are; the first `limit` come as they are written. Waits for the
    /// index and reads files, so off the main thread.
    func missingNames(limit: Int) -> (count: Int, first: [MissingName]) {
        let open = (index?.rows("""
            SELECT l.target_key, count(DISTINCT l.source_path), l.source_path, min(l.pos_from) FROM links l
            WHERE l.target_key != '' AND \(Self.isOpen) GROUP BY l.target_key ORDER BY 2 DESC, l.target_key
            """) { (key: $0.text(0), links: Int($0.int(1)), source: $0.text(2), from: Int($0.int(3))) } ?? []).filter { Self.isNoteName($0.key) }
        return (open.count, open.prefix(limit).map { link in
            // The text can be newer than the index: the key stands in for what is no longer there.
            let written = (try? read(link.source) as NSString).flatMap { Self.target(at: link.from, in: $0) }.map { ($0 as NSString).lastPathComponent }
            return MissingName(name: written.flatMap { NoteType.fold($0) == NoteType.fold(link.key) ? $0 : nil } ?? link.key, links: link.links)
        })
    }

    /// A link `l` of the index that no note answers to.
    private static let isOpen = """
        l.kind = 'wiki' AND (l.target_key != '' OR l.target_path_key IS NOT NULL)
          AND NOT EXISTS (SELECT 1 FROM note_claims c WHERE c.key = l.target_key)
          AND NOT EXISTS (SELECT 1 FROM notes n WHERE n.path_key = l.target_path_key)
        """

    /// Whether a link's target could be a note's: not a day, not a file.
    private static func isNoteName(_ target: String) -> Bool {
        let name = (target as NSString).lastPathComponent as NSString
        return !target.isEmpty && NoteSummary.day(titled: name as String) == nil && (name.pathExtension.isEmpty || VaultPath.classify(target) == nil)
    }

    /// The target of the wiki link that starts at `place`, as written.
    private static func target(at place: Int, in text: NSString) -> String? {
        guard place < text.length, let match = linkAt.firstMatch(in: text as String, range: NSRange(location: place, length: text.length - place)) else { return nil }
        return text.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
    }

    /// The target of the wiki link a range starts at.
    private static let linkAt = try! NSRegularExpression(pattern: #"\A!?\[\[([^\]\[|#\n\\]+)"#)
}
