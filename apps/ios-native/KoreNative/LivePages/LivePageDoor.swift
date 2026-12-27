import Foundation

/// The one way a live page learns of the vault: it asks, and gets plain data
/// back. No answer changes a note (a change is only looked up here, for a hand
/// to make: `LivePageAct`), no question takes SQL or a file path of its own,
/// and none is answered beyond what the page's mark says it reads
/// (`LivePageManifest.Scope`).
///
/// A private note is never in an answer, and no count or cap gives it away.
///
/// One door serves one open page: what it read of the notes stays in memory
/// until the page closes. Ask off the main thread.
final class LivePageDoor: @unchecked Sendable {
    let root: URL
    let index: VaultIndex
    private let scope: LivePageManifest.Scope
    let changes: LivePageManifest.Changes
    /// What was changed from this page, and not taken back, since it opened.
    private var deeds: [LivePageDeed] = []
    /// One question at a time: a page that asks a hundred gets them in turn.
    private let turn = NSLock()
    private let reader: MentionReader
    /// The answer being given leaves a note out (`unsettled(of:)`), and how
    /// many went out so. On `turn`.
    private var isBehind = false, sentBehind = 0
    /// Set while a page an agent wrote is tried: hears what it asked, and may
    /// answer as an empty vault would.
    let rehearsal: LivePageRehearsal?

    init(root: URL, index: VaultIndex, reads scope: LivePageManifest.Scope, changes: LivePageManifest.Changes = .init(), rehearsal: LivePageRehearsal? = nil) {
        self.root = root
        self.changes = changes
        self.index = index
        self.scope = scope
        self.rehearsal = rehearsal
        reader = MentionReader(root: root, index: index)
    }

    enum Refusal: Error, Equatable {
        /// The question is worded wrong: for the agent that wrote the page.
        case malformed(String)
        /// About notes the page's mark does not name.
        case outside(String)
        /// A type or a folder that is not in the vault (any more).
        case missing(Kind, String)
        /// A change the page's mark does not name.
        case unsaid(String)
        /// The index cannot be read now.
        case unavailable

        enum Kind: String {
            case type, folder
            func words(_ name: String) -> String { "\(rawValue) “\(name)”" }
        }

        var words: String {
            switch self {
            case .malformed(let why): "Kore did not understand the question: \(why)."
            case .outside(let what): "This page does not say that it reads \(what)."
            case .missing(let kind, let name): "There is no \(kind.words(name)) in this vault."
            case .unsaid(let what): "This page does not say that it changes \(what)."
            case .unavailable: "Kore can't read your notes right now."
            }
        }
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

    struct TasksQuestion: Equatable {
        var which: Which
        /// Those already done too.
        var done = false
        var limit = 200
        var after = 0
    }

    // MARK: Answers

    struct NoteAnswer: Encodable, Equatable {
        /// What `open` takes. The note's path; a page has no other use for it.
        let id: String
        let title: String
        let properties: [String: PropertyValue]
        /// The person changed it from this page: it stays where they left it.
        let acted: Bool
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

    /// One checkbox of a note, in the order it stands there.
    struct TaskAnswer: Encodable, Equatable {
        /// What `tick` takes (`TaskID`).
        let id: String
        /// The note's, for `open`.
        let note: String
        let title: String
        let text: String
        let done: Bool
        /// `YYYY-MM-DD`, when it has a day.
        let due: String?
        /// Where in the note `open` lands.
        let at: Int
        /// Ticked from this page: it stays in the answer, done.
        let acted: Bool
    }

    /// A task as a page hands it back: found again by its words, box left
    /// out, when the note changed above it.
    struct TaskID: Codable {
        let note: String, at: Int, words: String

        var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        init(note: String, at: Int, words: String) { (self.note, self.at, self.words) = (note, at, words) }
        init?(_ text: String) {
            guard let read = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)) else { return nil }
            self = read
        }
    }

    struct Page<Item: Encodable>: Encodable {
        let items: [Item]
        /// How many there are in all: a page that shows fewer says so.
        let total: Int
        /// `after` for the rest, when there is more.
        let next: Int?
        /// Asked-for properties that no note of the kind has.
        let missing: [String]
        /// Types and folders of the page's mark that are not in this vault,
        /// as `type “meeting”`: what it would find there is not in the answer.
        let absent: [String]
        /// Notes are still being read: the answer will grow, and nothing is
        /// called missing yet.
        let reading: Bool
    }

    static let limit = 500

    func notes(_ question: NotesQuestion) throws -> Page<NoteAnswer> {
        try answering {
            let (all, _) = try notes(which: question.which)
            let (values, missing) = try properties(question.properties, of: question.which, for: all.map(\.path))
            return try page(of: all, question.limit, question.after, missing) { answer($0, values) }
        }
    }

    func mentions(_ question: MentionsQuestion) throws -> Page<MentionedNote> {
        try answering {
            guard Self.isDay(question.since), Self.isDay(question.until) else { throw Refusal.malformed("since and until are days, written 2026-12-31") }
            let (wanted, hidden) = try notes(which: question.of)
            let found = try reader.mentions(of: wanted, hidden: hidden, in: try scopeSQL(), since: question.since, until: question.until, unsettled: unsettled(of:))
            let kept = wanted.indices.filter { (found[$0]?.count ?? 0) >= max(1, question.days) }
            let (values, missing) = try properties(question.properties, of: question.of, for: kept.map { wanted[$0].path })
            return try page(of: kept, question.limit, question.after, missing) { place in
                MentionedNote(note: answer(wanted[place], values), mentions: found[place] ?? [])
            }
        }
    }

    private func answer(_ note: Row, _ values: [String: [String: PropertyValue]]) -> NoteAnswer {
        NoteAnswer(id: note.path, title: note.title, properties: values[note.path] ?? [:], acted: deeds.contains { $0.path == note.path })
    }

    /// The tasks in the notes `which` names, note by note.
    func tasks(_ question: TasksQuestion) throws -> Page<TaskAnswer> {
        try answering {
            let (sql, values) = try sql(which: question.which)
            let ticked = Dictionary(grouping: deeds.filter { $0.task != nil }, by: \.path).mapValues { Set($0.compactMap(\.task)) }
            let isTicked = { (task: IndexedTask) in ticked[task.note]?.contains(task.words) == true }
            var found = try tasks(where: question.done || !ticked.isEmpty ? sql : "\(sql) AND t.checked = 0", values)
            if !question.done { found = found.filter { !$0.done || isTicked($0) } }
            return try page(of: found, question.limit, question.after) { task in
                let due = TaskDates.dueStamp(task.words)
                let text = due.map { (task.words as NSString).replacingCharacters(in: $0.full, with: "") } ?? task.words
                return TaskAnswer(id: TaskID(note: task.note, at: task.at, words: task.words).text, note: task.note, title: task.title,
                                  text: TaskText.plain(text), done: task.done, due: due?.date, at: task.at, acted: isTicked(task))
            }
        }
    }

    private struct IndexedTask {
        let note: String, title: String, raw: String, done: Bool, at: Int
        /// Everything after its box.
        var words: String { String(raw.dropFirst(3)) }
    }

    private func tasks(where sql: String, _ values: [SQLite.Value]) throws -> [IndexedTask] {
        let found = try index.standing("""
            SELECT n.path, n.title, t.raw, t.checked, t.marker_offset FROM tasks t JOIN notes n ON n.path = t.note_path
            WHERE \(Self.visible) AND \(sql) ORDER BY n.title_key, n.path, t.marker_offset
            """, values) { IndexedTask(note: $0.text(0), title: $0.text(1), raw: $0.text(2), done: $0.bool(3), at: Int($0.int(4))) }
        let unsettled = unsettled(of: found.map(\.note))
        return found.filter { !unsettled.contains($0.note) }
    }

    // MARK: Changes (LivePageDoorActs)

    func acted(_ deeds: [LivePageDeed]) {
        turn.lock()
        defer { turn.unlock() }
        self.deeds = deeds
    }

    /// The path to open for `id`, when the page may read that note.
    func opens(_ id: String) throws -> String {
        try answering {
            let (inScope, values) = try scopeSQL()
            let found = try index.standing("SELECT n.path FROM notes n WHERE \(Self.visible) AND \(inScope) AND n.path = ?", values + [.path(id)]) { $0.text(0) }
            guard let path = found.first, unsettled(of: found).isEmpty else { throw Refusal.outside("this note") }
            return path
        }
    }

    /// Changes when a note the page may read does, or one was left out of an
    /// answer: the page asks again.
    func stamp() throws -> String {
        try answering {
            let (inScope, values) = try scopeSQL()
            return try index.standing("SELECT count(*), total(n.mtime), total(n.id) FROM notes n WHERE \(Self.visible) AND \(inScope)", values) {
                "\($0.int(0)) \($0.int(1)) \($0.int(2)) \(sentBehind) \(index.isReadingNotes)"
            }.first ?? ""
        }
    }

    /// Whether the vault was still being read at that stamp.
    static func isReading(_ stamp: String) -> Bool { stamp.hasSuffix("true") }

    /// The notes as they stand, for something drawn of them to be kept with.
    func look(day: String) throws -> LivePageMemory.Look { .init(stamp: try stamp(), day: day, privacy: try privacy()) }

    /// Changes when a note is made private or no longer is.
    func privacy() throws -> String {
        try answering {
            try index.standing("SELECT count(*), total(id), total(id * id) FROM notes WHERE is_private = 1") { "\($0.int(0)) \($0.int(1)) \($0.int(2))" }.first ?? ""
        }
    }

    func answering<T>(_ answer: () throws -> T) throws -> T {
        turn.lock()
        defer { turn.unlock() }
        do {
            // A note saved in the middle of an answer is read, and the answer
            // given again. Not while many are read: that takes its time.
            for _ in 1..<5 {
                isBehind = false
                let given = Result { try answer() }
                if !isBehind || index.isReadingNotes { return try given.get() }
            }
            isBehind = false
            defer { if isBehind { sentBehind += 1 } }
            return try answer()
        } catch let refusal as Refusal { throw refusal } catch {
            print("[kore-native] live_page_ask_failed \(error)")
            throw Refusal.unavailable
        }
    }

    /// Those of `notes`, just read from the index, that were written since. An
    /// answer goes without: they may be private by now.
    private func unsettled(of notes: [String]) -> Set<String> {
        let unsettled = index.unsettled.intersection(notes)
        if !unsettled.isEmpty { isBehind = true }
        return unsettled
    }

    /// One answer of at most `limit` out of `all`, and where the rest starts.
    private func page<T, Item>(of all: [T], _ limit: Int, _ after: Int, _ missing: [String] = [], _ item: (T) -> Item) throws -> Page<Item> {
        let all = rehearsal?.isEmpty == true ? [] : all
        let start = min(max(0, after), all.count), end = min(all.count, start + min(max(1, limit), Self.limit))
        let absent = try absent()
        rehearsal?.heard(items: end - start, missing: missing, absent: absent)
        return Page(items: all[start..<end].map(item), total: all.count, next: end < all.count ? end : nil, missing: missing, absent: absent, reading: index.isReadingNotes)
    }

    static func isDay(_ text: String) -> Bool { DailyLayout.isCalendarDay(text) }

    // MARK: What the page may read

    /// Notes an answer may speak of. One that could not be read yet (size -1)
    /// may be private, so it waits; the words kept beside a file are no note,
    /// and the file may be a private note's.
    static let visible = "n.kind IN ('note', 'daily') AND n.is_private = 0 AND n.size >= 0"
        + VaultPath.descriptionSuffixes.map { " AND n.path NOT LIKE '%\($0)'" }.joined()

    func scopeSQL() throws -> (String, [SQLite.Value]) {
        var parts: [String] = [], values: [SQLite.Value] = []
        // A type that is gone is named in the answer (`absent`): the rest of
        // what the page reads still answers.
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
            let wanted = LivePageManifest.bare(TagMembership.fold(name))
            guard scope.types.map(LivePageManifest.bare).contains(where: { wanted == $0 || wanted.hasPrefix($0 + "/") }) else { throw Refusal.outside("the type “\(name)”") }
            let keys = try keys(ofType: wanted)
            guard !keys.isEmpty else {
                if index.isReadingNotes { return ("0", []) }
                throw Refusal.missing(.type, name)
            }
            let parts = keys.map(Self.typeSQL)
            return ("(" + parts.map(\.0).joined(separator: " OR ") + ")", parts.flatMap(\.1))
        case .folder(let name):
            guard let folder = DailyLayout.normalize(name), !folder.isEmpty else { throw Refusal.malformed("“\(name)” is not a folder inside the vault") }
            let wanted = TextRules.foldPath(folder)
            guard scope.folders.map(TextRules.foldPath).contains(where: { wanted == $0 || wanted.hasPrefix($0 + "/") }) else { throw Refusal.outside("the folder “\(name)”") }
            guard try holds(folder: folder) else { throw Refusal.missing(.folder, name) }
            return Self.folderSQL(folder)
        }
    }

    private func holds(folder: String) throws -> Bool {
        // By its notes first: a disk may tell `clients` from `Clients`, Kore does not.
        let (sql, values) = Self.folderSQL(folder)
        if try !index.standing("SELECT 1 FROM notes n WHERE \(Self.visible) AND \(sql) LIMIT 1", values, { _ in }).isEmpty { return true }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(folder).path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// What the mark names and this vault does not have (any more).
    private func absent() throws -> [String] {
        guard !index.isReadingNotes else { return [] }
        return try scope.types.filter { try keys(ofType: $0).isEmpty }.map { Refusal.Kind.type.words(LivePageManifest.bare($0)) }
            + scope.folders.filter { try !holds(folder: $0) }.map(Refusal.Kind.folder.words)
    }

    struct Row { let path: String, title: String }

    /// The notes `which` names, by title; `hidden` are the ones the page is
    /// not told of, kept so that their names are not taken for another's.
    private func notes(which: Which) throws -> (shown: [Row], hidden: [Row]) {
        let (sql, values) = try sql(which: which)
        let rows = try index.standing("SELECT n.path, n.title, (\(Self.visible)) FROM notes n WHERE n.kind IN ('note', 'daily') AND \(sql) ORDER BY n.title_key, n.path", values) {
            (row: Row(path: $0.text(0), title: $0.text(1)), isShown: $0.bool(2))
        }
        let unsettled = unsettled(of: rows.map(\.row.path))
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
        return (found, paths.isEmpty || index.isReadingNotes ? [] : keys.filter { !seen.contains($0) })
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
}
