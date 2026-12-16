import Foundation
import os
import SQLite3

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

    var id: String { path }

    /// The plain filter used without an index, and under three letters.
    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query) || preview.localizedStandardContains(query) || folder.localizedStandardContains(query)
    }

    /// The title to show: a daily note named by its date (`2026-12-03`)
    /// reads as the day, "Thursday 3 December", like Today shows it.
    var displayTitle: String {
        guard title.utf8.count == 10, let day = Self.isoDay.date(from: title) else { return title }
        // Tauri's daily title (`EEEE, MMMM d`, its mdy default): "Tuesday, December 8".
        return DatePrefs.mobileDayTitle(day)
    }

    private static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

/// The vault on disk: a folder of plain Markdown, exactly what the Tauri app
/// and Obsidian open. The prototype reads and writes files directly; when the
/// vault already carries Kore's index (`.kore/index.sqlite`, written by the
/// Rust index-store) the list comes from it instead of a folder walk.
struct Vault: Sendable {
    let root: URL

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
        return Vault(root: VaultLibrary.localBase.appendingPathComponent(VaultLibrary.firstDeviceFolder, isDirectory: true))
    }

    // MARK: List

    enum ListSource: String, Sendable { case index, walk }

    /// `progress` hears how far a walk is, paced (`ProgressPacer`); an index answers at once.
    func listNotes(progress: (@Sendable (FirstReadProgress) -> Void)? = nil) -> (notes: [NoteSummary], source: ListSource) {
        if let indexed = listFromIndex(), !indexed.isEmpty {
            return (indexed, .index)
        }
        return (listByWalking(progress: progress), .walk)
    }

    /// Reads the note list projection the Rust indexer keeps
    /// (crates/index-schema, migrations 0001 and 0005). Read-only: the
    /// prototype never writes the index.
    private func listFromIndex() -> [NoteSummary]? {
        let dbURL = root.appendingPathComponent(".kore/index.sqlite")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        // Newest schema first; older indexes lack `kind` (0014) or `is_pinned` (0004).
        let queries = [
            "SELECT path, title, preview, mtime, is_pinned FROM notes WHERE kind = 'note' ORDER BY mtime DESC",
            "SELECT path, title, preview, mtime, is_pinned FROM notes ORDER BY mtime DESC",
            "SELECT path, title, preview, mtime, 0 FROM notes ORDER BY mtime DESC",
        ]
        var stmt: OpaquePointer?
        for sql in queries {
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK { break }
            sqlite3_finalize(stmt)
            stmt = nil
        }
        guard stmt != nil else { return nil }
        defer { sqlite3_finalize(stmt) }
        var notes: [NoteSummary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let path = String(cString: sqlite3_column_text(stmt, 0))
            guard VaultPath.isNote(path) else { continue }
            let title = String(cString: sqlite3_column_text(stmt, 1))
            let preview = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let raw = Double(sqlite3_column_int64(stmt, 3))
            // The TS indexer stamps milliseconds; tolerate seconds too.
            let seconds = raw > 100_000_000_000 ? raw / 1000 : raw
            notes.append(NoteSummary(
                path: path,
                title: title,
                preview: preview,
                modified: Date(timeIntervalSince1970: seconds),
                folder: Self.folder(of: path),
                pinned: sqlite3_column_int(stmt, 4) != 0
            ))
        }
        return notes
    }

    /// Without an index: walk the folder, title from the file name, then refine
    /// titles and previews from the first 4 KB of each file, in parallel.
    private func listByWalking(progress: (@Sendable (FirstReadProgress) -> Void)? = nil) -> [NoteSummary] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [(URL, Date)] = []
        let walkRoot = root.standardizedFileURL.path
        // Kore's path rule: any `.md`, in any folder, but an asset's description.
        for case let url as URL in walker where VaultPath.isNote(String(url.standardizedFileURL.path.dropFirst(walkRoot.count + 1))) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            files.append((url, values?.contentModificationDate ?? .distantPast))
        }
        var notes = [NoteSummary?](repeating: nil, count: files.count)
        let rootPath = root.standardizedFileURL.path
        let naming = naming
        let kinds = NoteKinds(daily: DailyLayout.load(root: root), templates: NoteTemplates.Layout.load(root: root).folder)
        let total = files.count
        let read = OSAllocatedUnfairLock(initialState: (done: 0, pacer: ProgressPacer()))
        func report(_ step: Int) {
            guard let progress else { return }
            let next = read.withLock { state -> FirstReadProgress? in
                state.done += step
                let next = FirstReadProgress(done: state.done, total: total, worked: state.done, fromEmpty: true)
                return state.pacer.admit(next, now: .now) ? next : nil
            }
            if let next { progress(next) }
        }
        report(0)
        notes.withUnsafeMutableBufferPointer { out in
            let buffer = out
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                let (url, modified) = files[i]
                let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
                let head = Self.readHead(url)
                defer { report(1) }
                // As the index's `kind = 'note'`: no daily notes, templates or tag definitions.
                guard kinds.isNote(path, head: head) else { return }
                let parsed = NoteText.summarize(head, fileName: url.deletingPathExtension().lastPathComponent, path: path, naming: naming)
                buffer[i] = NoteSummary(path: path, title: parsed.title, preview: parsed.preview, modified: modified, folder: Self.folder(of: path), pinned: parsed.pinned, aliases: parsed.aliases)
            }
        }
        return notes.compactMap { $0 }.sorted { $0.modified > $1.modified }
    }

    private static func readHead(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        // A cut in the middle of a multi-byte character must not lose the note.
        return String(decoding: data, as: UTF8.self)
    }

    private static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// One note's row, read from its file: for intents and widgets, which
    /// run without the app's list in memory.
    func summary(of path: String) -> NoteSummary? {
        let target = url(for: path)
        guard let modified = (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        let parsed = NoteText.summarize(Self.readHead(target), fileName: target.deletingPathExtension().lastPathComponent, path: path, naming: naming)
        return NoteSummary(path: path, title: parsed.title, preview: parsed.preview, modified: modified, folder: Self.folder(of: path), pinned: parsed.pinned, aliases: parsed.aliases)
    }

    /// Ranked full-text matches from the index, else a filter of the list.
    func search(_ query: String, limit: Int = 20) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        if q.count >= 3, let found = SearchIndex(root: root)?.search(q, limit: limit) { return found }
        return Array(listNotes().notes.filter { $0.matches(q) }.prefix(limit))
    }

    // MARK: Read and write

    func url(for path: String) -> URL { root.appendingPathComponent(path) }

    /// How this vault names its notes (#872), read from its settings.
    var naming: NoteNaming { NoteNaming.load(root: root) }

    func read(_ path: String) throws -> String {
        try String(contentsOf: url(for: path), encoding: .utf8)
    }

    enum SaveOutcome: Sendable { case saved, merged(String) }

    /// Atomic write with Kore's compare-before-write rule (#437): when the file
    /// on disk is no longer the text this writer loaded, another writer (sync,
    /// the Mac, an agent) got there first, so the two merge three-way as Kore's
    /// note session merges: separate lines both land, the same lines changed
    /// two ways keep both versions, this side first. Never a copy file (#568).
    func save(_ text: String, to path: String, base: String) throws -> SaveOutcome {
        let target = url(for: path)
        let onDisk = try? String(contentsOf: target, encoding: .utf8)
        if let onDisk, onDisk != base, onDisk != text {
            let merged = NoteMerge.merge(base: base, ours: text, theirs: onDisk, newer: .ours)
                ?? NoteMerge.keepBoth(base: base, ours: text, theirs: onDisk, newer: .ours)
            try merged.write(to: target, atomically: true, encoding: .utf8)
            Vault.wrote(target)
            return .merged(merged)
        }
        // A daily note's folder may not exist yet: the first keystroke creates both.
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        Vault.wrote(target)
        return .saved
    }

    /// Adds `line` at the end of a note, creating the note (and its folder,
    /// for a daily) when it does not exist yet. One atomic write.
    func append(_ line: String, to path: String) throws {
        let target = url(for: path)
        var text = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        text += line + "\n"
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        Vault.wrote(target)
    }

    /// Lines moved here from another note: added at the end of `path`, which
    /// starts from `seed` (its template) when it does not exist yet.
    func appendBlock(_ block: String, to path: String, seed: String?) throws {
        let target = url(for: path)
        var text = (try? String(contentsOf: target, encoding: .utf8)) ?? (seed ?? "")
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        text += block.hasSuffix("\n") ? block : block + "\n"
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        Vault.wrote(target)
    }

    /// Takes back the last copy of `block` from `path` (an undone move).
    /// False when it is no longer there.
    func removeBlock(_ block: String, from path: String) throws -> Bool {
        let target = url(for: path)
        let text = try String(contentsOf: target, encoding: .utf8)
        let line = block.hasSuffix("\n") ? block : block + "\n"
        guard let found = text.range(of: line, options: .backwards) ?? text.range(of: block, options: .backwards) else { return false }
        var next = text
        next.removeSubrange(found)
        try next.write(to: target, atomically: true, encoding: .utf8)
        Vault.wrote(target)
        return true
    }

    /// A new note, named like Kore names untitled notes unless a name is
    /// given: `# name`, then the body, in `folder` (the root by default). A
    /// taken name gets " 2", " 3"… Returns the vault path.
    func createNote(named title: String = "Untitled", body: String = "", in folder: String = "", pinned: Bool = false) throws -> String {
        let stem = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = stem.isEmpty ? "Untitled" : stem
        let dir = folder.isEmpty ? "" : folder + "/"
        var path = dir + base + ".md"
        var n = 2
        while FileManager.default.fileExists(atPath: url(for: path).path) {
            path = "\(dir)\(base) \(n).md"
            n += 1
        }
        var text = pinned ? "---\npinned: true\n---\n" : ""
        text += title == "Untitled" && body.isEmpty ? "# " : "# \(title)\n"
        if !body.isEmpty { text += "\n" + body + "\n" }
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url(for: path), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: path))
        return path
    }

    /// Stores a file in `attachments/`, Obsidian's usual place, under a
    /// free name. Returns that name, for a `![[name]]` embed.
    func saveAttachment(_ data: Data, named name: String) throws -> String {
        let dir = url(for: "attachments")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var file = name, n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(file).path) {
            file = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            n += 1
        }
        try data.write(to: dir.appendingPathComponent(file), options: .atomic)
        Vault.wrote(dir.appendingPathComponent(file))
        return file
    }

    /// Moves every item of `old` into this vault (keeping what is already
    /// here), then removes `old`. False when something could not move.
    func moveIn(from old: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            for item in try fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
                let target = root.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: target.path) {
                    // Both have it: keep the newer capture, the older note moves aside.
                    try fm.moveItem(at: item, to: root.appendingPathComponent("Documents " + item.lastPathComponent))
                } else {
                    try fm.moveItem(at: item, to: target)
                }
            }
            try fm.removeItem(at: old)
            return true
        } catch {
            print("[kore-native] vault_move_error \(error.localizedDescription)")
            return false
        }
    }

    // MARK: First launch

    /// The two notes a new vault starts with.
    private static let starterNotes = [
        ("Welcome.md", """
        # Welcome to Kore Native

        This is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.

        - [ ] Open a note, type, and go back
        - [x] Every change is saved to the vault on disk
        - Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac

        > Speed first: the list, the editor and the save are all native.
        """),
        ("Ideas.md", "# Ideas\n\nA place for loose thoughts.\n"),
    ]

    /// Deletes the starter notes when nobody changed them, so connecting
    /// Kore Cloud doesn't add them to the user's real vault.
    /// Returns the paths it removed, so the list can drop them.
    @discardableResult
    func removeUntouchedStarterNotes() -> [String] {
        Self.starterNotes.compactMap { name, text in
            guard (try? read(name))?.utf8.elementsEqual(text.utf8) == true,
                  (try? FileManager.default.removeItem(at: url(for: name))) != nil else { return nil }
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

/// Tauri's note kinds (crates/index-schema 0014): the list, its counts and
/// All notes hold `note` only, never `daily`, `template` or `tag`.
struct NoteKinds: Sendable {
    let daily: DailyLayout
    let templates: String

    func isNote(_ path: String, head: String) -> Bool {
        if daily.date(of: path) != nil { return false }
        let folder = templates.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !folder.isEmpty, path.hasPrefix(folder + "/") { return false }
        return !Self.isTagDefinition(path, head: head)
    }

    /// `tags/<name>.md` marked `kore: tag` (or the old `lore: tag`) in its frontmatter.
    static func isTagDefinition(_ path: String, head: String) -> Bool {
        guard path.hasPrefix("tags/"), !path.dropFirst(5).contains("/"), head.hasPrefix("---") else { return false }
        let lines = head.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text == "---" { return false }
            if text == "kore: tag" || text == "lore: tag" { return true }
        }
        return false
    }
}
