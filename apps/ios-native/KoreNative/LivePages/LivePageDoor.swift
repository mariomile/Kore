import Foundation

/// The one way a live page learns of the vault: it asks, and gets plain data
/// back. There is no question that changes a note, none that takes SQL or a
/// file path of its own, and none that answers beyond what the page's mark
/// says it reads (`LivePageManifest.Scope`).
///
/// A private note is never in an answer, and no count or cap gives it away.
///
/// One door serves one open page: what it read of the notes stays in memory
/// until the page closes. Ask off the main thread.
final class LivePageDoor: @unchecked Sendable {
    private let root: URL
    private let index: VaultIndex
    private let scope: LivePageManifest.Scope
    /// One question at a time: a page that asks a hundred gets them in turn.
    private let turn = NSLock()
    private var read: [String: ReadNote] = [:]
    private var readFor: Int?

    init(root: URL, index: VaultIndex, reads scope: LivePageManifest.Scope) {
        self.root = root
        self.index = index
        self.scope = scope
    }

    enum Refusal: Error, Equatable {
        /// The question is worded wrong: for the agent that wrote the page.
        case malformed(String)
        /// About notes the page's mark does not name.
        case outside(String)
        /// A type or a folder that is not in the vault (any more).
        case missing(Kind, String)
        /// The index cannot be read now.
        case unavailable

        enum Kind: String { case type, folder }
    }

    // MARK: Questions

    /// Which notes: a type's, or a folder's.
    enum Which: Equatable { case type(String), folder(String) }

    struct NotesQuestion: Equatable {
        var which: Which
        /// Frontmatter keys to answer with.
        var properties: [String] = []
        var limit = 200
        var after = 0
    }

    struct MentionsQuestion: Equatable {
        /// The notes to look for, by link or by full name.
        var of: Which
        var properties: [String] = []
        /// Days, `YYYY-MM-DD`, both included.
        var since: String
        var until: String
        /// Only those mentioned on at least this many days.
        var days = 1
        var limit = 200
        var after = 0
    }

    // MARK: Answers

    struct NoteAnswer: Encodable, Equatable {
        /// What `open` takes. The note's path; a page has no other use for it.
        let id: String
        let title: String
        let properties: [String: PropertyValue]
    }

    enum PropertyValue: Encodable, Equatable {
        case text(String), number(Double), flag(Bool), list([String])

        func encode(to encoder: Encoder) throws {
            var out = encoder.singleValueContainer()
            switch self {
            case .text(let text): try out.encode(text)
            case .number(let number): try out.encode(number)
            case .flag(let flag): try out.encode(flag)
            case .list(let items): try out.encode(items)
            }
        }
    }

    struct Mention: Encodable, Equatable {
        /// Where the words are: a sentence, a heading, the note's own title,
        /// or a property (`attendees`), which has no words to quote.
        enum Place: String, Encodable { case sentence, heading, title, property }

        let day: String
        let note: String
        let title: String
        let daily: Bool
        let place: Place
        let text: String
        /// Where in the note `open` lands.
        let at: Int
    }

    struct MentionedNote: Encodable, Equatable {
        let note: NoteAnswer
        /// One a day, oldest first.
        let mentions: [Mention]
    }

    struct Page<Item: Encodable>: Encodable {
        let items: [Item]
        /// How many there are in all: a page that shows fewer says so.
        let total: Int
        /// `after` for the rest, when there is more.
        let next: Int?
        /// Asked-for properties that no note of the kind has.
        let missing: [String]
        /// Notes are still being read: the answer will grow.
        let reading: Bool
    }

    static let limit = 500

    func notes(_ question: NotesQuestion) throws -> Page<NoteAnswer> {
        try answering {
            let (all, _) = try notes(which: question.which)
            let part = Self.part(all, question.limit, question.after)
            let (values, missing) = try properties(question.properties, of: question.which, for: part.items.map(\.path))
            return Page(items: part.items.map { NoteAnswer(id: $0.path, title: $0.title, properties: values[$0.path] ?? [:]) },
                        total: all.count, next: part.next, missing: missing, reading: index.isReadingNotes)
        }
    }

    func mentions(_ question: MentionsQuestion) throws -> Page<MentionedNote> {
        try answering {
            guard Self.isDay(question.since), Self.isDay(question.until) else { throw Refusal.malformed("since and until are days, written 2026-12-31") }
            let (wanted, hidden) = try notes(which: question.of)
            let found = try mentions(of: wanted, hidden: hidden, since: question.since, until: question.until)
            let kept = wanted.indices.filter { (found[$0]?.count ?? 0) >= max(1, question.days) }
            let part = Self.part(kept, question.limit, question.after)
            let (values, missing) = try properties(question.properties, of: question.of, for: part.items.map { wanted[$0].path })
            return Page(items: part.items.map { i in
                MentionedNote(note: NoteAnswer(id: wanted[i].path, title: wanted[i].title, properties: values[wanted[i].path] ?? [:]), mentions: found[i] ?? [])
            }, total: kept.count, next: part.next, missing: missing, reading: index.isReadingNotes)
        }
    }

    /// The path to open for `id`, when the page may read that note.
    func opens(_ id: String) throws -> String {
        try answering {
            let (inScope, values) = try scopeSQL()
            let found = try index.standing("SELECT n.path FROM notes n WHERE \(Self.visible) AND \(inScope) AND n.path = ?", values + [.path(id)]) { $0.text(0) }
            guard let path = found.first, !index.unsettled.contains(path) else { throw Refusal.outside("this note") }
            return path
        }
    }

    /// Changes when a note the page may read does, and only then.
    func stamp() throws -> String {
        try answering {
            let (inScope, values) = try scopeSQL()
            return try index.standing("SELECT count(*), total(n.mtime), total(n.id) FROM notes n WHERE \(Self.visible) AND \(inScope)", values) {
                "\($0.int(0)) \($0.int(1)) \($0.int(2)) \(index.isReadingNotes)"
            }.first ?? ""
        }
    }

    /// Changes when a note is made private or no longer is.
    func privacy() throws -> String {
        try answering {
            try index.standing("SELECT count(*), total(id), total(id * id) FROM notes WHERE is_private = 1") { "\($0.int(0)) \($0.int(1)) \($0.int(2))" }.first ?? ""
        }
    }

    private func answering<T>(_ answer: () throws -> T) throws -> T {
        turn.lock()
        defer { turn.unlock() }
        do { return try answer() } catch let refusal as Refusal { throw refusal } catch {
            print("[kore-native] live_page_ask_failed \(error)")
            throw Refusal.unavailable
        }
    }

    private static func part<T>(_ all: [T], _ limit: Int, _ after: Int) -> (items: [T], next: Int?) {
        let start = min(max(0, after), all.count), end = min(all.count, start + min(max(1, limit), Self.limit))
        return (Array(all[start..<end]), end < all.count ? end : nil)
    }

    static func isDay(_ text: String) -> Bool { DailyLayout.isCalendarDay(text) }

    // MARK: What the page may read

    /// Notes an answer may speak of. One that could not be read yet (size -1)
    /// may be private, so it waits.
    private static let visible = "n.kind IN ('note', 'daily') AND n.is_private = 0 AND n.size >= 0"

    private func scopeSQL() throws -> (String, [SQLite.Value]) {
        var parts: [String] = [], values: [SQLite.Value] = []
        // A type that is gone is named when the page asks about it: the rest
        // of what it reads still answers.
        let types = try scope.types.flatMap { try keys(ofType: $0) }
        for (sql, bound) in types.map(Self.typeSQL) + scope.folders.map(Self.folderSQL) {
            parts.append(sql)
            values += bound
        }
        if scope.daily { parts.append("n.daily_date IS NOT NULL") }
        return ("(" + (parts.isEmpty ? "0" : parts.joined(separator: " OR ")) + ")", values)
    }

    private static func typeSQL(_ key: String) -> (String, [SQLite.Value]) {
        ("EXISTS (SELECT 1 FROM tags t WHERE t.note_path = n.path AND t.member = 1 AND (t.tag_key = ? OR (t.tag_key >= ? AND t.tag_key < ?)))",
         [.text(key), .text(key + "/"), .text(key + "0")])
    }

    private static func folderSQL(_ folder: String) -> (String, [SQLite.Value]) {
        let key = TextRules.foldPath(folder)
        return ("(n.path_key >= ? AND n.path_key < ?)", [.text(key + "/"), .text(key + "0")])
    }

    /// The tags a type's name stands for here: `person` is `type/person` in a
    /// vault that files its types under `type/`. Empty when there is none.
    private func keys(ofType name: String) throws -> [String] {
        try (name.hasPrefix("type/") ? [name] : ["type/" + name, name]).filter { key in
            try !index.standing("""
                SELECT 1 FROM notes WHERE kind = 'tag' AND path_key = ?1
                UNION ALL SELECT 1 FROM tags t JOIN notes n ON n.path = t.note_path
                WHERE t.member = 1 AND (t.tag_key = ?2 OR (t.tag_key >= ?2 || '/' AND t.tag_key < ?2 || '0')) AND \(Self.visible) LIMIT 1
                """, [.text(TextRules.foldPath("tags/\(key).md")), .text(key)]) { _ in }.isEmpty
        }
    }

    /// The rows that `which` names, refused when the page's mark does not name it.
    private func sql(which: Which) throws -> (String, [SQLite.Value]) {
        switch which {
        case .type(let name):
            let bare = { (type: String) in type.hasPrefix("type/") ? String(type.dropFirst(5)) : type }
            let wanted = bare(TagMembership.fold(name))
            guard scope.types.contains(where: { wanted == bare($0) || wanted.hasPrefix(bare($0) + "/") }) else { throw Refusal.outside("the type “\(name)”") }
            let keys = try keys(ofType: wanted)
            guard !keys.isEmpty else { throw Refusal.missing(.type, name) }
            let parts = keys.map(Self.typeSQL)
            return ("(" + parts.map(\.0).joined(separator: " OR ") + ")", parts.flatMap(\.1))
        case .folder(let name):
            guard let folder = DailyLayout.normalize(name), !folder.isEmpty else { throw Refusal.malformed("“\(name)” is not a folder inside the vault") }
            let wanted = TextRules.foldPath(folder)
            guard scope.folders.map(TextRules.foldPath).contains(where: { wanted == $0 || wanted.hasPrefix($0 + "/") }) else { throw Refusal.outside("the folder “\(name)”") }
            let (sql, values) = Self.folderSQL(folder)
            // By its notes first: a disk may tell `clients` from `Clients`, Kore does not.
            var isFolder: ObjCBool = false
            guard try !index.standing("SELECT 1 FROM notes n WHERE \(Self.visible) AND \(sql) LIMIT 1", values, { _ in }).isEmpty
                || (FileManager.default.fileExists(atPath: root.appendingPathComponent(folder).path, isDirectory: &isFolder) && isFolder.boolValue)
            else { throw Refusal.missing(.folder, name) }
            return (sql, values)
        }
    }

    private struct Row { let path: String, title: String }

    /// The notes `which` names, by title; `hidden` are the ones the page is
    /// not told of, kept so that their names are not taken for another's.
    private func notes(which: Which) throws -> (shown: [Row], hidden: [Row]) {
        let (sql, values) = try sql(which: which)
        let rows = try index.standing("SELECT n.path, n.title, (\(Self.visible)) FROM notes n WHERE n.kind IN ('note', 'daily') AND \(sql) ORDER BY n.title_key, n.path", values) {
            (row: Row(path: $0.text(0), title: $0.text(1)), isShown: $0.bool(2))
        }
        // Written since it was read, while many are: it may be private by now.
        let unsettled = index.unsettled
        let isShown = { (row: Row, isVisible: Bool) in isVisible && !unsettled.contains(row.path) }
        return (rows.filter { isShown($0.row, $0.isShown) }.map(\.row), rows.filter { !isShown($0.row, $0.isShown) }.map(\.row))
    }

    // MARK: Properties

    private func properties(_ keys: [String], of which: Which, for paths: [String]) throws -> ([String: [String: PropertyValue]], missing: [String]) {
        guard !keys.isEmpty else { return ([:], []) }
        guard keys.count <= LivePageManifest.scopeLimit else { throw Refusal.malformed("too many properties") }
        let (sql, values) = try sql(which: which)
        let marks = keys.map { _ in "?" }.joined(separator: ",")
        let rows = try index.standing("""
            SELECT p.note_path, p.key, p.value, p.value_type FROM note_properties p JOIN notes n ON n.path = p.note_path
            WHERE p.key IN (\(marks)) AND \(Self.visible) AND \(sql)
            """, keys.map(SQLite.Value.text) + values) { (path: $0.text(0), key: $0.text(1), value: $0.text(2), kind: $0.text(3)) }
        let wanted = Set(paths)
        var found: [String: [String: PropertyValue]] = [:], seen: Set<String> = []
        for row in rows {
            seen.insert(row.key)
            if wanted.contains(row.path) { found[row.path, default: [:]][row.key] = Self.value(row.value, row.kind) }
        }
        // None of a new type's notes may have it yet: only a vault that has
        // such notes can be missing one.
        return (found, paths.isEmpty ? [] : keys.filter { !seen.contains($0) })
    }

    private static func value(_ text: String, _ kind: String) -> PropertyValue {
        switch kind {
        case "number": Double(text).map(PropertyValue.number) ?? .text(text)
        case "boolean": .flag(text == "true")
        case "list": .list(((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String] ?? []).map(shown))
        default: .text(shown(text))
        }
    }

    /// `[[Studio Nord]]` as `Studio Nord`.
    private static func shown(_ text: String) -> String { text.contains("[[") ? LatestDecision.plainInline(text) : text }

    // MARK: Mentions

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

    private func mentions(of wanted: [Row], hidden: [Row], since: String, until: String) throws -> [Int: [Mention]] {
        let (inScope, values) = try scopeSQL()
        let dated = try index.standing("""
            SELECT id, path, title, day, daily, mtime, size FROM (
              SELECT n.id AS id, n.path AS path, n.title AS title, \(Self.day) AS day, n.daily_date IS NOT NULL AS daily, n.mtime AS mtime, n.size AS size
              FROM notes n WHERE \(Self.visible) AND \(inScope))
            WHERE day >= ? AND day <= ?
            """, values + [.text(since), .text(until)]) {
            Dated(id: $0.int(0), path: $0.text(1), title: $0.text(2), day: $0.text(3), isDaily: $0.bool(4), stamp: "\($0.int(5))/\($0.int(6))")
        }
        guard !dated.isEmpty, !wanted.isEmpty else { return [:] }
        let unsettled = index.unsettled

        // The hidden come after the wanted: found, so that a first name two
        // share is nobody's, and dropped before anything leaves `read`.
        let known = wanted + hidden
        let place = Dictionary(uniqueKeysWithValues: known.enumerated().map { ($1.path, $0) })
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
            DispatchQueue.concurrentPerform(iterations: unread.count) { i in
                autoreleasepool { buffer[i] = self.read(unread[i], finder: finder, links: links[unread[i].path] ?? [], wanted: wanted.count) }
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
        // name alone. Trusted only there, and only when no one else in the
        // note shares it.
        let firsts = Dictionary(grouping: found.keys) { finder.firstWord(of: $0) ?? "" }
        for (first, owners) in firsts where !first.isEmpty && owners.count == 1 {
            guard let owner = owners.first, let known = found[owner], known.place != .sentence,
                  let i = words.indices.first(where: { i in !sentences[i].isHeading && words[i].contains { $0.key == first && $0.isCapital } }) else { continue }
            add(owner, .sentence, sentences[i].text, sentences[i].from)
        }
        return ReadNote(stamp: note.stamp, found: found.filter { $0.key < wanted })
    }

    static let sentenceLimit = 400

    private static func clipped(_ text: String) -> String {
        text.count <= sentenceLimit ? text : text.prefix(sentenceLimit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
