import Foundation

/// One row of the note list.
struct NoteSummary: Identifiable, Hashable, Sendable {
    /// Vault-relative path, `/`-separated: the note's identity, as in Kore.
    let path: String
    var title: String
    var preview: String
    var modified: Date
    var folder: String
    /// `pinned: true` in the frontmatter: shown on top of the Notes list.
    var pinned = false
    /// Frontmatter `aliases:`: other names `[[links]]` reach it by.
    var aliases: [String] = []
    /// `pinned: <number>`: its place among the pinned notes.
    var pinOrder: Double? = nil

    var id: String { path }

    /// The plain filter of a list in memory.
    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query) || preview.localizedStandardContains(query) || folder.localizedStandardContains(query)
    }

    /// The title to show: a daily note named by its date (`2026-12-03`)
    /// reads as the day, "Thursday 3 December", like Today shows it.
    var displayTitle: String {
        // Tauri's daily title (`EEEE, MMMM d`, its mdy default): "Tuesday, December 8".
        Self.day(titled: title).map { DatePrefs.mobileDayTitle($0) } ?? title
    }

    /// The name as a source at the foot of a page: a day with its weekday and
    /// year ("Tue, December 22nd, 2026"), since a list's days can be years apart.
    var sourceTitle: String { Self.day(titled: title).map { DatePrefs.dayLabel($0) } ?? title }

    /// The day a note titled by its date is about.
    static func day(titled title: String) -> Date? { title.utf8.count == 10 ? isoDay.date(from: title) : nil }

    private static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

extension [NoteSummary] {
    /// The list, last changed first, without the notes at `gone` and with `read` in.
    func replacing(_ gone: Set<String>, with read: [NoteSummary]) -> [NoteSummary] {
        (filter { !gone.contains($0.path) } + read).sorted { $0.modified > $1.modified }
    }
}

/// The vault on disk: a folder of plain Markdown, exactly what the Tauri app
/// and Obsidian open. Notes are read and written as files; everything asked
/// across them comes from the app's own index of the vault (`VaultIndex`).
struct Vault: Sendable {
    let root: URL
    /// Set when this is no vault but the way to one file outside any
    /// (`OutsideFile.home`): the folder that file is in.
    var outside: URL?

    /// The App Group the app and its widgets share: the vault lives in its
    /// container so the Today widget reads the same files.
    static let appGroup = "group.app.kore.native.proto"
    static var shared: UserDefaults? { UserDefaults(suiteName: appGroup) }

    /// The vault the app opened last: the app writes its path (`VaultLibrary`)
    /// each time a vault opens, and the widgets, the share sheet and Shortcuts
    /// read it here. Before any launch it is where earlier builds kept it.
    static func resolve() -> Vault {
        if let path = shared?.string(forKey: VaultLibrary.pathKey), !path.isEmpty {
            return Vault(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        return Vault(root: VaultLibrary.deviceRoot(VaultLibrary.firstDeviceFolder))
    }

    // MARK: List

    /// Every note, newest first, checked against the files as they are now.
    /// `progress` hears how far the first read is, paced (`ProgressPacer`).
    func listNotes(progress: (@Sendable (FirstReadProgress) -> Void)? = nil) -> [NoteSummary] {
        guard let index else { return listByWalking(.note) }
        index.refresh(progress: progress)
        return indexedNotes()
    }

    /// The notes an earlier listing stored, at once and without waiting for
    /// the folder: nil until a first listing ran to its end (or when none can be read), so
    /// a launch shows the list it closed with while the check runs.
    func storedNotes() -> [NoteSummary]? {
        guard let index, !index.rowsNow("SELECT 1 FROM meta WHERE key = 'listed'", [], { _ in }).isEmpty else { return nil }
        let notes = index.rowsNow("SELECT \(NoteSummary.columns) FROM notes n WHERE n.kind = 'note' ORDER BY n.mtime DESC, n.path", [], { NoteSummary($0) })
        guard !notes.isEmpty else { return nil }
        var aliases: [String: [String]] = [:]
        for (path, alias) in index.rowsNow("SELECT note_path, alias FROM aliases ORDER BY rowid", [], { ($0.text(0), $0.text(1)) }) { aliases[path, default: []].append(alias) }
        return notes.map { note in
            guard let names = aliases[note.path] else { return note }
            var note = note
            note.aliases = names
            return note
        }
    }

    /// Every note as the index has it, without another look at the folder.
    func indexedNotes() -> [NoteSummary] {
        guard let index, let notes = try? index.current("SELECT \(NoteSummary.columns) FROM notes n WHERE n.kind = 'note' ORDER BY n.mtime DESC, n.path", [], { NoteSummary($0) }) else { return listByWalking(.note) }
        var aliases: [String: [String]] = [:]
        for (path, alias) in index.rows("SELECT note_path, alias FROM aliases ORDER BY rowid", [], { ($0.text(0), $0.text(1)) }) { aliases[path, default: []].append(alias) }
        return notes.map { note in
            guard let names = aliases[note.path] else { return note }
            var note = note
            note.aliases = names
            return note
        }
    }

    private static let pinnedDaysQuery = "SELECT \(NoteSummary.columns) FROM notes n WHERE n.kind = 'daily' AND n.is_pinned = 1"

    /// The pinned daily notes, which no list of notes holds.
    func pinnedDays() -> [NoteSummary] {
        guard let index, let days = try? index.current(Self.pinnedDaysQuery, [], { NoteSummary($0) }) else { return listByWalking(.daily).filter(\.pinned) }
        return days
    }

    /// The pinned days an earlier listing stored, beside `storedNotes`.
    func storedPinnedDays() -> [NoteSummary] {
        index?.rowsNow(Self.pinnedDaysQuery, [], { NoteSummary($0) }) ?? []
    }

    /// A widget or the share sheet has no index, and the app's may fail (a
    /// full disk): the folder, and the first 4 KB of each note, in parallel.
    private func listByWalking(_ kind: IndexedNote.Kind) -> [NoteSummary] {
        let layout = NoteLayout.load(root: root)
        let files = markdownPaths()
        var notes = [NoteSummary?](repeating: nil, count: files.count)
        notes.withUnsafeMutableBufferPointer { out in
            let buffer = out
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                let (path, modified) = files[i]
                let target = url(for: path)
                let head = Self.readHead(target)
                guard layout.kind(of: path, definesTag: NoteFrontmatter(head).definesTag) == kind else { return }
                let parsed = NoteText.summarize(head: head, path: path, naming: layout.naming) { (try? read(path)) ?? head }
                buffer[i] = NoteSummary(path: path, title: parsed.title, preview: parsed.preview, modified: modified, folder: Self.folder(of: path), pinned: parsed.pinned, aliases: parsed.aliases, pinOrder: parsed.pinOrder)
            }
        }
        return notes.compactMap { $0 }.sorted { $0.modified > $1.modified }
    }

    private static func readHead(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        // A cut in the middle of a multi-byte character must not lose the note.
        return String(decoding: (try? handle.read(upToCount: NoteText.headLength)) ?? Data(), as: UTF8.self)
    }

    static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// One note's row, read from its file: for intents and widgets, which
    /// run without the app's list in memory.
    func summary(of path: String) -> NoteSummary? {
        let target = url(for: path)
        guard let modified = (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        let parsed = NoteText.summarize((try? read(path)) ?? "", path: path, naming: naming)
        return NoteSummary(path: path, title: parsed.title, preview: parsed.preview, modified: modified, folder: Self.folder(of: path), pinned: parsed.pinned, aliases: parsed.aliases, pinOrder: parsed.pinOrder)
    }

    /// The note a `[[link]]` names, as Kore resolves it: the exact file, else
    /// the note with the strongest claim on the name (a day, a title, an
    /// alias, a file name). `waiting` is for every thread but the main one.
    func resolve(link: String, waiting: Bool = true) -> String? {
        guard let index else { return nil }
        return Self.resolve(link: link) { sql, value in
            waiting ? index.rows(sql, [value]) { $0.text(0) } : index.rowsNow(sql, [value]) { $0.text(0) }
        }
    }

    /// `resolve(link:)`, for a caller with its own way to ask the index.
    static func resolve(link: String, asking rows: (String, SQLite.Value) -> [String]) -> String? {
        guard let reference = NoteReference.wiki(link) else { return nil }
        func path(_ sql: String, _ value: String) -> String? { rows(sql, .text(value)).first }
        if let exact = reference.path, let found = path("SELECT path FROM notes WHERE path_key = ? AND kind != 'template' ORDER BY path LIMIT 1", TextRules.foldPath(exact)) { return found }
        guard let key = reference.key, !key.isEmpty else { return nil }
        return path("SELECT note_path FROM note_keys WHERE key = ?", key)
    }

    /// The note called exactly `name`, with whatever it holds (`C# notes`).
    func resolve(name: String) -> String? {
        index?.rows("SELECT note_path FROM note_keys WHERE key = ?", [.text(TextRules.fold(name))]) { $0.text(0) }.first
    }

    /// The newest notes whose title or path holds `query`, as the index
    /// stands: for a picker on the main thread.
    func titled(_ query: String, limit: Int) -> [NoteSummary] {
        index?.rowsNow("""
            SELECT \(NoteSummary.columns) FROM notes n
            WHERE n.kind = 'note' AND (instr(n.title_key, ?1) > 0 OR instr(n.path_key, ?2) > 0) ORDER BY n.mtime DESC, n.path LIMIT \(limit)
            """, [.text(TextRules.fold(query)), .text(TextRules.foldPath(query))]) { NoteSummary($0) } ?? []
    }

    /// A note's row and member tags from the index; nil when it is not a
    /// `note` (a daily note, a template, a tag's definition) or not there.
    func indexed(_ path: String) -> (note: NoteSummary, tags: [String])? {
        guard let index, var note = index.rows("SELECT \(NoteSummary.columns) FROM notes n WHERE n.path = ? AND n.kind = 'note'", [.path(path)], { NoteSummary($0) }).first else { return nil }
        note.aliases = index.rows("SELECT alias FROM aliases WHERE note_path = ? ORDER BY rowid", [.path(path)]) { $0.text(0) }
        return (note, index.rows("SELECT tag_key FROM tags WHERE note_path = ? AND member = 1 ORDER BY rowid", [.path(path)]) { $0.text(0) })
    }

    // MARK: Read and write

    func url(for path: String) -> URL { root.appendingPathComponent(path) }

    /// How this vault names its notes (#872), read from its settings.
    var naming: NoteNaming { NoteNaming.load(root: root) }

    func read(_ path: String) throws -> String {
        try String(contentsOf: url(for: path), encoding: .utf8)
    }

    /// When the file at `path` last changed, nil when it can't be told.
    func modified(_ path: String) -> Date? {
        (try? url(for: path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    enum SaveOutcome: Sendable { case saved, merged(String) }

    /// Moved lines as they landed in a note: the note's whole text right
    /// after, and the lines' UTF-16 offset in it.
    struct BlockLanding: Sendable, Equatable {
        let piece: String
        let text: String
        let at: Int
    }

    /// Atomic write with Kore's compare-before-write rule (#437): when the file
    /// on disk is no longer the text this writer loaded, another writer (sync,
    /// the Mac, an agent) got there first, so the two merge three-way as Kore's
    /// note session merges: separate lines both land, the same lines changed
    /// two ways keep both versions, this side first. Never a copy file (#568).
    func save(_ text: String, to path: String, base: String) throws -> SaveOutcome {
        var outcome = SaveOutcome.saved
        try change(path) { onDisk in
            guard let onDisk, onDisk != base, onDisk != text else { outcome = .saved; return text }
            let merged = NoteMerge.merge(base: base, ours: text, theirs: onDisk, newer: .ours)
                ?? NoteMerge.keepBoth(base: base, ours: text, theirs: onDisk, newer: .ours)
            outcome = .merged(merged)
            return merged
        }
        return outcome
    }

    /// Adds `line` at the end of a note, creating the note (and its folder,
    /// for a daily) when it does not exist yet. One atomic write.
    func append(_ line: String, to path: String) throws {
        try change(path) { onDisk in
            var text = onDisk ?? ""
            if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
            return text + line + "\n"
        }
    }

    /// Lines moved here from another note: added at the end of `path`, which
    /// starts from `seed` (its template) when it does not exist yet. Returns
    /// where they landed, for an undo to take back exactly those lines.
    @discardableResult
    func appendBlock(_ block: String, to path: String, seed: String?) throws -> BlockLanding {
        let piece = block.hasSuffix("\n") ? block : block + "\n"
        var landing = BlockLanding(piece: piece, text: "", at: 0)
        try change(path) { onDisk in
            var text = onDisk ?? (seed ?? "")
            if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
            landing = BlockLanding(piece: piece, text: text + piece, at: text.utf16.count)
            return landing.text
        }
        return landing
    }

    /// A note's text, or nil only when there is no file at all. A file that
    /// can't be read (not UTF-8, no permission, an iCloud placeholder not
    /// downloaded yet) throws: a write never starts from nothing over bytes
    /// it couldn't read.
    static func existingText(_ url: URL) throws -> String? {
        guard present(url) else { return nil }
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile where !present(url) {
            return nil
        }
    }

    /// Writes `next(what the note holds)` to `path`: over the text it read,
    /// or, when there was no file, only as a new one. A file that appeared
    /// in between (another app's) is read and decided again, never replaced unread.
    func change(_ path: String, _ next: (String?) throws -> String) throws {
        let target = url(for: path)
        try Self.writing(target) {
            if outside != nil {
                try Self.inPlace(target) { place in
                    // Gone from its folder: never made again.
                    guard let onDisk = try Self.existingText(place) else { throw CocoaError(.fileNoSuchFile) }
                    try Self.swapIn(Data(next(onDisk).utf8), at: place)
                }
                return Vault.wrote(target)
            }
            for _ in 0..<3 {
                let onDisk = try Self.existingText(target)
                let text = try next(onDisk)
                if onDisk != nil {
                    try text.write(to: target, atomically: true, encoding: .utf8)
                    Vault.wrote(target)
                    return
                }
                // A daily note's folder may not exist yet: the first keystroke creates both.
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                do {
                    if Self.present(target) { throw CocoaError(.fileWriteFileExists) }
                    try Data(text.utf8).write(to: target, options: .withoutOverwriting)
                    Vault.wrote(target)
                    return
                } catch CocoaError.fileWriteFileExists {
                    continue
                }
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }

    /// Changes a file's bytes from what it holds now (a canvas after an
    /// edit). Nil from `next` leaves the file as it is.
    func changeFile(_ path: String, _ next: (Data) throws -> Data?) throws {
        let target = url(for: path)
        try Self.writing(target) {
            if outside != nil {
                try Self.inPlace(target) { place in
                    if let data = try next(Data(contentsOf: place)) { try Self.swapIn(data, at: place) }
                }
            } else {
                guard let data = try next(Data(contentsOf: target)) else { return }
                try data.write(to: target, options: .atomic)
            }
            Vault.wrote(target)
        }
    }

    /// Reads and writes a file another app may hold too. iCloud Drive and any
    /// app that has it open wait meanwhile, so none writes between the two.
    /// One that doesn't let go in time fails this write, never the next.
    private static func inPlace(_ target: URL, _ body: (URL) throws -> Void) throws {
        #if canImport(Darwin)
        let coordinator = NSFileCoordinator()
        let limit = DispatchWorkItem { coordinator.cancel() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3, execute: limit)
        defer { limit.cancel() }
        var refused: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: target, options: .forMerging, error: &refused) { place in
            do { try body(place) } catch { failure = error }
        }
        if let error = refused ?? failure { throw error }
        #else
        try body(target)
        #endif
    }

    /// Puts `data` in place of a file: all of it or none, with the file's own
    /// dates, tags and permissions. In a folder Kore may not write in, it goes
    /// straight into the file, which gets its old bytes back if that fails.
    private static func swapIn(_ data: Data, at target: URL) throws {
        let fm = FileManager.default
        // A swap only asks the folder: a locked file stays as it is.
        guard fm.isWritableFile(atPath: target.path) else { throw CocoaError(.fileWriteNoPermission) }
        if let place = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) {
            defer { try? fm.removeItem(at: place) }
            let next = place.appendingPathComponent(target.lastPathComponent)
            try data.write(to: next)
            if (try? fm.replaceItemAt(target, withItemAt: next)) != nil { return }
        }
        let old = try Data(contentsOf: target)
        do { try data.write(to: target) } catch {
            try? old.write(to: target)
            throw error
        }
    }

    /// Changes a file's bytes from what it holds now (a canvas after an
    /// edit). Nil from `next` leaves the file as it is.
    func changeFile(_ path: String, _ next: (Data) throws -> Data?) throws {
        let target = url(for: path)
        if outside != nil {
            try Self.inPlace(target) { place in
                if let data = try next(Data(contentsOf: place)) { try Self.swapIn(data, at: place) }
            }
        } else {
            guard let data = try next(Data(contentsOf: target)) else { return }
            try data.write(to: target, options: .atomic)
        }
        Vault.wrote(target)
    }

    /// Reads and writes a file another app may hold too. iCloud Drive and any
    /// app that has it open wait meanwhile, so none writes between the two.
    /// One that doesn't let go in time fails this write, never the next.
    private static func inPlace(_ target: URL, _ body: (URL) throws -> Void) throws {
        #if canImport(Darwin)
        let coordinator = NSFileCoordinator()
        let limit = DispatchWorkItem { coordinator.cancel() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3, execute: limit)
        defer { limit.cancel() }
        var refused: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: target, options: .forMerging, error: &refused) { place in
            do { try body(place) } catch { failure = error }
        }
        if let error = refused ?? failure { throw error }
        #else
        try body(target)
        #endif
    }

    /// Puts `data` in place of a file: all of it or none, with the file's own
    /// dates, tags and permissions. In a folder Kore may not write in, it goes
    /// straight into the file, which gets its old bytes back if that fails.
    private static func swapIn(_ data: Data, at target: URL) throws {
        let fm = FileManager.default
        // A swap only asks the folder: a locked file stays as it is.
        guard fm.isWritableFile(atPath: target.path) else { throw CocoaError(.fileWriteNoPermission) }
        if let place = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) {
            defer { try? fm.removeItem(at: place) }
            let next = place.appendingPathComponent(target.lastPathComponent)
            try data.write(to: next)
            if (try? fm.replaceItemAt(target, withItemAt: next)) != nil { return }
        }
        let old = try Data(contentsOf: target)
        do { try data.write(to: target) } catch {
            try? old.write(to: target)
            throw error
        }
    }

    /// Takes moved lines back out of `path` (an undone move), only where
    /// they are sure to be the ones that landed: at their place while the
    /// note still starts as the move left it, else the one copy of them in
    /// it. False, and nothing written, when they are gone or there are two
    /// copies: the newer one may be pasted text that must stay.
    func removeBlock(_ landing: BlockLanding, from path: String) throws -> Bool {
        try writing(path) {
            let text = try read(path) as NSString
            let piece = landing.piece as NSString
            let found: NSRange
            // Lines written after them since (another copy pasted below) leave
            // the note starting with the text the move left.
            if text.hasPrefix(landing.text) {
                found = NSRange(location: landing.at, length: piece.length)
            } else {
                guard let only = Self.onlyCopy(of: landing.piece, in: text as String) else { return false }
                found = only
            }
            try change(path) { _ in text.replacingCharacters(in: found, with: "") }
            return true
        }
    }

    /// The range of `piece` when it starts a line exactly once in `text`.
    static func onlyCopy(of piece: String, in text: String) -> NSRange? {
        let ns = text as NSString
        var found: NSRange?
        var from = 0
        while from < ns.length {
            let hit = ns.range(of: piece, range: NSRange(location: from, length: ns.length - from))
            guard hit.location != NSNotFound else { break }
            if hit.location == 0 || ns.character(at: hit.location - 1) == 10 {
                if found != nil { return nil }
                found = hit
            }
            from = hit.location + 1
        }
        return found
    }

    /// A new note, named like Kore names untitled notes unless a name is
    /// given: `# name`, then the body, in `folder` (the root by default). A
    /// taken name gets " 2", " 3"… `properties` are set in the frontmatter in
    /// order, in the same single write. Returns the vault path.
    func createNote(named title: String = "Untitled", body: String = "", in folder: String = "", pinned: Bool = false,
                    properties: [(key: String, value: FrontmatterValue)] = []) throws -> String {
        let text = properties.reduce(Self.newNoteText(title: title, body: body, pinned: pinned)) {
            NoteText.settingProperty($0, key: $1.key, value: $1.value)
        }
        return try writeNewNote(text, named: title, in: folder)
    }

    /// The text `createNote(named:)` starts a note with.
    static func newNoteText(title: String, body: String = "", pinned: Bool = false) -> String {
        var text = pinned ? "---\npinned: true\n---\n" : ""
        text += title == "Untitled" && body.isEmpty ? "# " : "# \(title)\n"
        if !body.isEmpty { text += "\n" + body + "\n" }
        return text
    }

    /// Writes a whole new note once, under the first free name for `title`
    /// in `folder`, never over a file there. Nothing is written when it fails.
    func writeNewNote(_ text: String, named title: String, in folder: String) throws -> String {
        let stem = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            // No link could name a file with one.
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A line turned into a note can be long.
        let base = stem.isEmpty ? "Untitled" : String(stem.prefix(Self.longestStem)).trimmingCharacters(in: .whitespaces)
        let dir = folder.isEmpty ? "" : folder + "/"
        var path = dir + base + ".md"
        var n = 2
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        while true {
            do {
                // Never over a note there, evicted to iCloud or landed meanwhile.
                if Vault.present(url(for: path)) { throw CocoaError(.fileWriteFileExists) }
                try Data(text.utf8).write(to: url(for: path), options: .withoutOverwriting)
                Vault.wrote(url(for: path))
                return path
            } catch CocoaError.fileWriteFileExists {
                path = "\(dir)\(base) \(n).md"
                n += 1
            }
        }
    }

    /// Stores a file in the vault's attachment folder (`attachmentFolder`:
    /// `assets`, or the one Obsidian names), under a free name. Returns that
    /// name, for a `![[name]]` embed.
    func saveAttachment(_ data: Data, named name: String) throws -> String {
        let target = try freeAttachment(named: name)
        try data.write(to: target, options: .atomic)
        Vault.wrote(target)
        return target.lastPathComponent
    }

    /// The same for a file already on disk, whatever its size: it is moved, never read.
    func moveAttachment(from source: URL) throws -> String {
        let target = try freeAttachment(named: source.lastPathComponent)
        try FileManager.default.moveItem(at: source, to: target)
        Vault.wrote(target)
        return target.lastPathComponent
    }

    private func freeAttachment(named given: String) throws -> URL {
        let dir = url(for: attachmentFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // These would end or split the `![[name]]` that embeds it.
        let name = given.components(separatedBy: CharacterSet(charactersIn: "#^|[]")).joined(separator: "-")
        return Self.freeURL(named: name, in: dir)
    }

    /// `name` in `folder`, or the first free "name 2" after it.
    static func freeURL(named name: String, in folder: URL) -> URL {
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var file = name, copy = 2
        while present(folder.appendingPathComponent(file)) {
            file = ext.isEmpty ? "\(stem) \(copy)" : "\(stem) \(copy).\(ext)"
            copy += 1
        }
        return folder.appendingPathComponent(file)
    }

    // MARK: First launch

    /// The two notes a new vault starts with.
    private static let starterNotes = [
        ("Welcome.md", """
        # Welcome to Kore

        Your notes are plain Markdown files in a folder you own.

        - [ ] Open a note, type, and go back
        - [x] Every change is saved to the vault on disk
        - Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac

        > Speed first: the list, the editor and the save are all native.
        """),
        ("Ideas.md", "# Ideas\n\nA place for loose thoughts.\n"),
    ]

    /// The welcome note of the builds called Kore Native: vaults they started
    /// still hold it, and it is just as untouched there.
    private static let earlierStarterNotes = [
        ("Welcome.md", """
        # Welcome to Kore Native

        This is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.

        - [ ] Open a note, type, and go back
        - [x] Every change is saved to the vault on disk
        - Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac

        > Speed first: the list, the editor and the save are all native.
        """),
    ]

    /// Deletes the starter notes when nobody changed them, so connecting
    /// Kore Cloud doesn't add them to the user's real vault.
    /// Returns the paths it removed, so the list can drop them.
    @discardableResult
    func removeUntouchedStarterNotes() -> [String] {
        (Self.starterNotes + Self.earlierStarterNotes).compactMap { name, text in
            guard (try? read(name))?.utf8.elementsEqual(text.utf8) == true,
                  (try? FileManager.default.removeItem(at: url(for: name))) != nil else { return nil }
            Vault.wrote(url(for: name))
            return name
        }
    }

    func seedIfEmpty() {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let isEmpty = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).isEmpty
        guard isEmpty else { return }
        if let seed = Bundle.main.url(forResource: "SeedVault", withExtension: nil),
           let items = try? fm.contentsOfDirectory(at: seed, includingPropertiesForKeys: nil) {
            for item in items {
                try? fm.copyItem(at: item, to: root.appendingPathComponent(item.lastPathComponent))
            }
            return
        }
        for (name, text) in Self.starterNotes {
            try? text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
            Vault.wrote(root.appendingPathComponent(name))
        }
    }
}
