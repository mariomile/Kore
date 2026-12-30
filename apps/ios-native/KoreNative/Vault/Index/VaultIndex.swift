import Foundation
import os

/// What the app knows of a vault without opening its files: titles, links,
/// tags, tasks, properties and every word, read once by `IndexedNote` and kept
/// in SQLite. The tables and the rules that read them are Kore's own
/// (crates/index-schema, packages/core/src/indexing), so search, backlinks and
/// counts answer as they do on the Mac.
///
/// The file is this device's alone, in Application Support: never in the
/// vault, never synced, and safe to delete, since the notes rebuild it. Every
/// write of a file (`Vault.wrote`, and what sync brings) is read again in the
/// background; a question asked before that is done waits for it.
final class VaultIndex: @unchecked Sendable {
    /// Raise when the tables change: the file starts over.
    private static let schema = 7
    /// Notes read and saved together. An interrupted first read resumes
    /// after the last batch.
    private static let batch = 256

    private static let open = OSAllocatedUnfairLock(initialState: [String: VaultIndex]())

    /// The one index of the vault at `root`. Nil in a widget or the share
    /// sheet, which cannot reach this app's files and read the vault's own.
    static func shared(for root: URL) -> VaultIndex? {
        guard Bundle.main.bundleURL.pathExtension != "appex" else { return nil }
        let place = place(root)
        return open.withLock { known in
            if let index = known[place] { return index }
            let index = VaultIndex(root: root, file: file(for: root))
            known[place] = index
            return index
        }
    }

    /// Deletes what was kept of a vault that left this device.
    static func forget(_ root: URL) {
        open.withLock { $0[place(root)] = nil }
        for kept in files(for: root) { try? FileManager.default.removeItem(at: kept) }
    }

    /// A file of something else worked out from the vault's notes, beside the
    /// index and, like it, this device's alone: it goes when the vault does.
    static func companion(_ name: String, for root: URL) -> URL {
        let stem = stem(for: root)
        return stem.deletingLastPathComponent().appendingPathComponent("\(stem.lastPathComponent).\(name)")
    }

    /// Everything kept of a vault.
    private static func files(for root: URL) -> [URL] {
        let stem = stem(for: root), folder = stem.deletingLastPathComponent()
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(stem.lastPathComponent + ".") }
            .map(folder.appendingPathComponent)
    }

    /// Named after its tables: two builds of the app can be open on one vault,
    /// and in one file each would delete the other's.
    static func file(for root: URL) -> URL { companion("v\(schema).sqlite", for: root) }

    /// Deletes the indexes of builds nobody has used for a week.
    private static func sweep(_ root: URL) {
        let ours = file(for: root).lastPathComponent
        let others = files(for: root).filter { $0.lastPathComponent.contains(".sqlite") && !$0.lastPathComponent.hasPrefix(ours) }
        let written = others.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        guard let last = written.max(), last.timeIntervalSinceNow < -7 * 86_400 else { return }
        for old in others { try? FileManager.default.removeItem(at: old) }
    }

    /// One spelling for a path: iOS hands out its folders both with and
    /// without `/private`, and Foundation drops it only from files that exist,
    /// so a file just deleted would look like one of another vault.
    private static func place(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") ? String(path.dropFirst("/private".count)) : path
    }

    /// Named after the vault's place, without the container id iOS changes.
    private static func stem(for root: URL) -> URL {
        let place = place(root).replacingOccurrences(
            of: "/Containers/(Data/Application|Shared/AppGroup)/[^/]+", with: "/$1", options: .regularExpression)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in place.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return URL.applicationSupportDirectory.appendingPathComponent("Index/\(String(hash, radix: 16))")
    }

    private static func delete(_ file: URL) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
    }

    let root: URL
    private let file: URL
    /// Reading files and writing the index, one thing at a time.
    private let queue = DispatchQueue(label: "app.kore.vault-index", qos: .utility)
    /// Opening the file, and letting it go: a question that does not wait
    /// opens it itself, off `queue`.
    private let door = NSRecursiveLock()
    /// Changed behind `door`, used on `queue` only.
    private var writer: SQLite?
    /// Used on `queue` only.
    private var layout: NoteLayout?

    private struct State {
        var reader: SQLite?
        var searcher: SQLite?
        /// The main thread's own: it never takes turns with a long question.
        var glancer: SQLite?
        /// Files written since they were last read.
        var pending: Set<String> = []
        /// The whole folder has to be looked at: at first, and after a
        /// change that names no single note.
        var needsListing = true
        /// Many notes are being read: what is saved so far can be searched.
        var isReading = false
        /// Files taken out of `pending` are still being read or saved.
        var isCatchingUp = false
        /// The file is there and as this version writes it.
        var isOpened = false
        /// The file every connection above, and the writer, is on.
        var ours: FileNumber?
        /// Hears how far a read is, whichever question set it going.
        var progress: (@Sendable (FirstReadProgress) -> Void)?
        var observer: NSObjectProtocol?

        var isCurrent: Bool { pending.isEmpty && !needsListing }

        /// Nothing is open on a file that `found` has taken the place of.
        func holds(_ found: FileNumber?) -> Bool { ours == nil || found == ours }
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(root: URL, file: URL) {
        self.root = root
        self.file = file
        let prefix = Self.place(root) + "/"
        let observer = NotificationCenter.default.addObserver(forName: .koreVaultWrote, object: nil, queue: nil) { [weak self] note in
            guard let path = (note.object as? URL).map(Self.place), path.hasPrefix(prefix) else { return }
            self?.wrote([String(path.dropFirst(prefix.count))])
        }
        state.withLockUnchecked { $0.observer = observer }
    }

    deinit { state.withLockUnchecked { $0.observer }.map(NotificationCenter.default.removeObserver) }

    // MARK: Staying current

    /// Files at `paths` were written, moved or removed: read them again.
    func wrote(_ paths: [String]) {
        let files = paths.map(\.precomposedStringWithCanonicalMapping)
        let isListing = files.contains(where: changesMany)
        let wakes = state.withLockUnchecked { state in
            let wasCurrent = state.isCurrent
            state.pending.formUnion(files.filter(Self.isRead))
            if isListing { state.needsListing = true }
            return wasCurrent && !state.isCurrent
        }
        // A failure is the next question's to meet.
        if wakes { queue.async { try? self.catchUp() } }
    }

    private static func isRead(_ path: String) -> Bool { VaultPath.isNote(path) || describedAsset(path) != nil }

    /// The vault's settings, a folder, or something gone that may have been one.
    private func changesMany(_ path: String) -> Bool {
        if Self.isRead(path) { return false }
        if path == ".kore.json" || path == ".kore/cloud-layout.json" || path.hasPrefix(".obsidian/") { return true }
        var isFolder: ObjCBool = false
        return !FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &isFolder) || isFolder.boolValue
    }

    /// The asset a description file beside it speaks of.
    private static func describedAsset(_ path: String) -> String? {
        let suffix = VaultPath.descriptionSuffixes[0]
        return path.hasSuffix(suffix) && !VaultPath.isNote(path) && !path.hasPrefix(".") ? String(path.dropLast(suffix.count)) : nil
    }

    /// Compares the whole folder with the index and reads what differs:
    /// edits made outside the app say nothing of themselves.
    func refresh(progress: (@Sendable (FirstReadProgress) -> Void)? = nil) {
        state.withLockUnchecked {
            $0.needsListing = true
            if let progress { $0.progress = progress }
        }
        defer { if progress != nil { state.withLockUnchecked { $0.progress = nil } } }
        try? repairing { try queue.sync { try catchUp() } }
    }

    /// Asks the system to read the index into memory ahead of the first
    /// query, as the search field opens. Returns at once; the first 64 MB
    /// at most.
    func warm() {
        #if canImport(Darwin)
        let handle = Darwin.open(file.path, O_RDONLY)
        guard handle >= 0 else { return }
        defer { close(handle) }
        var info = stat()
        guard fstat(handle, &info) == 0 else { return }
        var ahead = radvisory(ra_offset: 0, ra_count: Int32(min(info.st_size, 64 << 20)))
        _ = fcntl(handle, F_RDADVISE, &ahead)
        #endif
    }

    /// Waits until every write so far is in the index. Taking the turn is
    /// the wait: the last of them may still be being saved.
    private func settle() throws {
        try queue.sync { if !state.withLockUnchecked({ $0.isCurrent }) { try catchUp() } }
    }

    /// Something written is not in the index yet.
    var isBehind: Bool { state.withLockUnchecked { !$0.isCurrent || $0.isCatchingUp } }

    /// `settle`, for a caller that must not hold a thread meanwhile. False
    /// when it failed: what is saved is still the best answer there is.
    func settled() async -> Bool {
        await withCheckedContinuation { done in
            // A page is waiting: not at the queue's own background pace.
            queue.async(qos: .userInitiated, flags: .enforceQoS) {
                let isCurrent = self.state.withLockUnchecked { $0.isCurrent }
                done.resume(returning: isCurrent || (try? self.catchUpOrStartOver()) != nil)
            }
        }
    }

    /// `repairing`, for work already on `queue`.
    private func catchUpOrStartOver() throws {
        do { try catchUp() } catch {
            try mend(after: error)
            try catchUp()
        }
    }

    private func catchUp() throws {
        // Taken before any file is read: a write from here on is read after.
        let (paths, isListing) = state.withLockUnchecked { state in
            defer { (state.pending, state.needsListing, state.isCatchingUp) = ([], false, true) }
            return (state.pending, state.needsListing)
        }
        defer { state.withLockUnchecked { $0.isCatchingUp = false } }
        do {
            let db = try opened()
            if isListing { try list(into: db) } else if !paths.isEmpty { try update(paths, in: db) }
        } catch {
            // The next question tries again.
            state.withLockUnchecked { $0.needsListing = true }
            print("[kore-native] index_failed \(error)")
            throw error
        }
    }

    /// Closes the file, for the next question to open or make it. Deleting it
    /// loses nothing: the notes hold everything in it.
    private func letGo(deleting: Bool) {
        door.lock()
        defer { door.unlock() }
        writer = nil
        // Closed, then deleted, in one hold of the lock: a question asked
        // meanwhile cannot open the old file again.
        state.withLockUnchecked {
            ($0.reader, $0.searcher, $0.glancer, $0.ours, $0.needsListing, $0.isOpened) = (nil, nil, nil, nil, true, false)
            if deleting { Self.delete(file) }
        }
    }

    /// Readies the index to be asked again after `error`; throws it when
    /// asking again would not help. On `queue`.
    private func mend(after error: Error) throws {
        guard state.withLockUnchecked({ $0.holds(FileNumber(file)) }) else {
            // Deleted, or made again by another copy of the app. What is still
            // open has no name, and the next launch never sees it.
            return letGo(deleting: false)
        }
        let failure = error as? SQLite.Failure
        if failure?.isDamage == true { return letGo(deleting: true) }
        if failure?.isCutOff == true { return letGo(deleting: false) }
        // The tables are not in it, or were not when this was asked.
        if failure?.isUnknownName == true {
            if (try? Self.schema(of: SQLite(file, readOnly: true))) != Self.schema { letGo(deleting: true) }
            return
        }
        // Another question mended it while this one waited.
        if !(error is Replaced) { throw error }
    }

    private struct Unreadable: Error {}
    /// No file, or not the one the rest of the index is on.
    private struct Replaced: Error {}

    /// Which file has a name now: one made again under it has another.
    private struct FileNumber: Equatable {
        private let disk: UInt64, number: UInt64

        init?(_ url: URL) {
            guard let found = WriteDesk.status(of: url) else { return nil }
            (disk, number) = (UInt64(truncatingIfNeeded: found.st_dev), UInt64(found.st_ino))
        }
    }

    private struct File: Sendable {
        let path: String
        /// Milliseconds, as the desktop index keeps it.
        let modified: Int64
        let size: Int64
    }

    private func list(into db: SQLite) throws {
        // Until a first listing is done there is nothing to wait for. Only a
        // listing that ran to its end counts: one killed half way is first again.
        let isFirst = try db.rows("SELECT 1 FROM meta WHERE key = 'listed'", [], { _ in }).isEmpty
        state.withLockUnchecked { $0.isReading = isFirst }
        defer { state.withLockUnchecked { $0.isReading = false } }
        guard let (notes, descriptions) = listing() else { throw Unreadable() }
        // Finding the daily notes' place may write `.kore.json`.
        _ = DailyLayout.load(root: root, files: notes.map(\.path))
        let layout = NoteLayout.load(root: root)
        self.layout = layout

        let stamp = "\(IndexedNote.projection);\(layout.key)"
        if try db.rows("SELECT value FROM meta WHERE key = 'stamp'", [], { $0.text(0) }).first != stamp {
            // The same files read differently now. Marked rather than
            // dropped, so the old answers stand until each is read again.
            try db.transaction {
                try db.run("UPDATE notes SET size = -1")
                try db.run("INSERT OR REPLACE INTO meta VALUES ('stamp', ?)", .text(stamp))
            }
        }

        var known: [String: (modified: Int64, size: Int64)] = [:]
        for row in try db.rows("SELECT path, mtime, size FROM notes", [], { ($0.text(0), $0.int(1), $0.int(2)) }) { known[row.0] = (row.1, row.2) }
        var changed: [File] = []
        for file in notes {
            let old = known.removeValue(forKey: file.path)
            if old?.modified != file.modified || old?.size != file.size { changed.append(file) }
        }
        if !known.isEmpty { try db.transaction { for path in known.keys { try remove(path, from: db) } } }

        // A description's words belong to the notes that show its asset.
        var described: [String: Int64] = [:]
        for row in try db.rows("SELECT path, mtime FROM descriptions", [], { ($0.text(0), $0.int(1)) }) { described[row.0] = row.1 }
        let fresh = descriptions.filter { described.removeValue(forKey: $0.path) != $0.modified }
        if !fresh.isEmpty || !described.isEmpty {
            try db.transaction {
                for path in described.keys { try db.run("DELETE FROM descriptions WHERE path = ?", .text(path)) }
                for file in fresh { try db.run("INSERT OR REPLACE INTO descriptions VALUES (?, ?)", .text(file.path), .int(file.modified)) }
            }
            let showing = Set(try (fresh.map(\.path) + described.keys).flatMap { try self.notes(showing: $0, in: db) })
            let queued = Set(changed.map(\.path))
            changed += notes.filter { showing.contains($0.path) && !queued.contains($0.path) }
        }

        // Newest first: what is likely asked for is there soonest.
        changed.sort { $0.modified > $1.modified }
        // Only a first listing is "Preparing notes": a re-read (an update
        // changed how notes read, iCloud touched files) keeps the list it has.
        try read(changed, into: db, layout: layout, of: notes.count, fromEmpty: isFirst)
        if isFirst { try db.run("INSERT OR REPLACE INTO meta VALUES ('listed', '1')") }
        if changed.count > Self.batch { try db.script("PRAGMA optimize; PRAGMA wal_checkpoint(TRUNCATE)") }
    }

    private func update(_ paths: Set<String>, in db: SQLite) throws {
        let layout = self.layout ?? NoteLayout.load(root: root)
        self.layout = layout
        var notes = paths.filter(VaultPath.isNote)
        for path in paths.subtracting(notes) {
            if let file = file(at: path) {
                try db.run("INSERT OR REPLACE INTO descriptions VALUES (?, ?)", .text(path), .int(file.modified))
            } else {
                try db.run("DELETE FROM descriptions WHERE path = ?", .text(path))
            }
            notes.formUnion(try self.notes(showing: path, in: db))
        }
        let files = notes.compactMap(file(at:))
        let gone = notes.subtracting(files.map(\.path))
        if !gone.isEmpty { try db.transaction { for path in gone { try remove(path, from: db) } } }
        try read(files, into: db, layout: layout, of: files.count, fromEmpty: false)
    }

    private func notes(showing description: String, in db: SQLite) throws -> [String] {
        guard let asset = Self.describedAsset(description) else { return [] }
        return try db.rows("SELECT note_path FROM attachments WHERE path = ?", [.text(asset)]) { $0.text(0) }
    }

    /// Reads `files` in parallel and saves them batch by batch.
    private func read(_ files: [File], into db: SQLite, layout: NoteLayout, of total: Int, fromEmpty: Bool) throws {
        state.withLockUnchecked { $0.isReading = files.count > Self.batch }
        defer { state.withLockUnchecked { $0.isReading = false } }
        var done = total - files.count
        var pacer = ProgressPacer()
        func report() {
            guard let progress = state.withLockUnchecked({ $0.progress }) else { return }
            let next = FirstReadProgress(done: done, total: total, worked: done - (total - files.count), fromEmpty: fromEmpty)
            if pacer.admit(next, now: .now) { progress(next) }
        }
        report()
        for start in stride(from: 0, to: files.count, by: Self.batch) {
            let part = files[start..<min(start + Self.batch, files.count)]
            var read = [(note: IndexedNote, assets: String)?](repeating: nil, count: part.count)
            read.withUnsafeMutableBufferPointer { buffer in
                let buffer = buffer
                DispatchQueue.concurrentPerform(iterations: part.count) { i in
                    autoreleasepool {
                        let path = part[start + i].path
                        guard let data = try? Data(contentsOf: self.root.appendingPathComponent(path)) else { return }
                        let note = IndexedNote(path: path, source: String(decoding: data, as: UTF8.self), layout: layout)
                        buffer[i] = (note, self.descriptions(of: note.attachments))
                    }
                }
            }
            try db.transaction {
                for (file, read) in zip(part, read) {
                    if let read {
                        try save(read.note, assets: read.assets, file: file, in: db)
                    } else if self.file(at: file.path) == nil {
                        try remove(file.path, from: db)
                    } else if try db.rows("SELECT 1 FROM notes WHERE path = ?", [.text(file.path)], { _ in }).isEmpty {
                        // Not readable now (still in iCloud): listed by its
                        // name, with a size that has the next listing try again.
                        try save(IndexedNote(path: file.path, source: "", layout: layout), assets: "", file: File(path: file.path, modified: file.modified, size: -1), in: db)
                    }
                }
            }
            done += part.count
            report()
        }
    }

    private static let descriptionLimit = 8_000

    /// The words kept beside a note's files (asset-description-text.ts).
    private func descriptions(of assets: [String]) -> String {
        var bodies: [String] = []
        var length = 0
        for asset in assets where length < Self.descriptionLimit {
            guard let data = try? Data(contentsOf: root.appendingPathComponent(asset + VaultPath.descriptionSuffixes[0])) else { continue }
            let body = TextRules.trim(String(NoteText.splitFrontmatter(String(decoding: data, as: UTF8.self)).1))
            if body.isEmpty { continue }
            bodies.append(body)
            length += body.utf16.count
        }
        let text = bodies.joined(separator: "\n\n")
        return text.utf16.count > Self.descriptionLimit ? TextRules.string(Array(text.utf16.prefix(Self.descriptionLimit))) : text
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]

    /// Every note and every asset description; nil when the folder cannot be
    /// read now, which says nothing about what is in it.
    private func listing() -> (notes: [File], descriptions: [File])? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil,
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(Self.keys), options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs]) else { return nil }
        var notes: [File] = [], descriptions: [File] = []
        for case let url as URL in walker where url.pathExtension == "md" {
            let path = url.relativePath.precomposedStringWithCanonicalMapping
            let isNote = VaultPath.isNote(path)
            guard isNote || Self.describedAsset(path) != nil, let file = Self.file(url, path: path) else { continue }
            if isNote { notes.append(file) } else { descriptions.append(file) }
        }
        return (notes, descriptions)
    }

    /// The note the disk lists at exactly `path`, capitals included.
    private func file(at path: String) -> File? {
        let url = root.appendingPathComponent(path)
        guard url.nameOnDisk?.precomposedStringWithCanonicalMapping == (path as NSString).lastPathComponent else { return nil }
        return Self.file(url, path: path)
    }

    private static func file(_ url: URL, path: String) -> File? {
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
        let modified = values.contentModificationDate ?? .distantPast
        return File(path: path, modified: Int64(modified.timeIntervalSince1970 * 1000), size: Int64(values.fileSize ?? 0))
    }

    // MARK: The tables

    /// The index's file, made when it isn't there. Any thread may ask.
    @discardableResult
    private func opened() throws -> SQLite {
        door.lock()
        defer { door.unlock() }
        if let writer {
            try state.withLockUnchecked { try hold(&$0) }
            return writer
        }
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Rebuilt from the notes, so no backup needs it.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let db: SQLite
        do { db = try create() } catch where error is OtherSchema || (error as? SQLite.Failure)?.isDamage == true {
            letGo(deleting: true)
            db = try create()
        }
        // Gone again already: the next question starts afresh.
        try state.withLockUnchecked { try hold(&$0) }
        writer = db
        state.withLockUnchecked { $0.isOpened = true }
        Self.sweep(root)
        return db
    }

    private struct OtherSchema: Error {}

    private func create() throws -> SQLite {
        let db = try SQLite(file, readOnly: false)
        try db.script("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL")
        guard try Self.schema(of: db) != Self.schema else { return db }
        // Two copies of the app may make it at once: the second to get here
        // finds it made.
        try db.script("BEGIN IMMEDIATE")
        if try Self.schema(of: db) != Self.schema {
            guard try db.rows("SELECT 1 FROM sqlite_master", [], { _ in }).isEmpty else { throw OtherSchema() }
            try db.script(Self.tables + "PRAGMA user_version = \(Self.schema)")
        }
        try db.script("COMMIT")
        return db
    }

    private static func schema(of db: SQLite) throws -> Int {
        try db.rows("PRAGMA user_version", [], { Int($0.int(0)) }).first ?? 0
    }

    /// Kore's tables and views (crates/index-schema/migrations), without what
    /// only the Mac uses. Links are addressed by name or by exact file; the
    /// strongest claim on a name wins, then the first path.
    private static let tables = """
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE descriptions (path TEXT PRIMARY KEY, mtime INTEGER NOT NULL) WITHOUT ROWID;
        CREATE TABLE notes (
          id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, path_key TEXT NOT NULL, title TEXT NOT NULL, title_key TEXT NOT NULL,
          preview TEXT NOT NULL, kind TEXT NOT NULL, daily_date TEXT, is_private INTEGER NOT NULL, is_pinned INTEGER NOT NULL, pinned_order REAL,
          has_conflict INTEGER NOT NULL, mtime INTEGER NOT NULL, size INTEGER NOT NULL, note_id TEXT);
        CREATE INDEX notes_path_key ON notes(path_key);
        CREATE INDEX notes_mtime ON notes(mtime DESC);
        CREATE INDEX notes_id ON notes(note_id) WHERE note_id IS NOT NULL;
        CREATE INDEX notes_conflict ON notes(path) WHERE has_conflict = 1;
        CREATE TABLE note_claims (note_path TEXT NOT NULL, key TEXT NOT NULL, tier INTEGER NOT NULL, PRIMARY KEY (key, tier, note_path)) WITHOUT ROWID;
        CREATE INDEX note_claims_note ON note_claims(note_path, key);
        CREATE TABLE aliases (note_path TEXT NOT NULL, alias TEXT NOT NULL);
        CREATE INDEX aliases_note ON aliases(note_path);
        CREATE TABLE links (
          source_path TEXT NOT NULL, kind TEXT NOT NULL, target_key TEXT NOT NULL, target_path_key TEXT, pos_from INTEGER NOT NULL,
          relation TEXT);
        CREATE INDEX links_source ON links(source_path);
        CREATE INDEX links_target ON links(target_key);
        CREATE INDEX links_target_path ON links(target_path_key) WHERE target_path_key IS NOT NULL;
        CREATE INDEX links_relation ON links(relation) WHERE relation IS NOT NULL;
        CREATE TABLE tags (note_path TEXT NOT NULL, tag TEXT NOT NULL, tag_key TEXT NOT NULL, member INTEGER NOT NULL);
        CREATE INDEX tags_note ON tags(note_path);
        CREATE INDEX tags_key ON tags(tag_key, note_path);
        CREATE TABLE note_properties (note_path TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, value_type TEXT NOT NULL);
        CREATE INDEX note_properties_note ON note_properties(note_path, key);
        CREATE TABLE attachments (note_path TEXT NOT NULL, path TEXT NOT NULL);
        CREATE INDEX attachments_note ON attachments(note_path);
        CREATE INDEX attachments_path ON attachments(path);
        CREATE TABLE tasks (
          note_path TEXT NOT NULL, marker_offset INTEGER NOT NULL, raw TEXT NOT NULL, text TEXT NOT NULL, checked INTEGER NOT NULL,
          depth INTEGER NOT NULL, is_shared INTEGER NOT NULL, last_comment TEXT);
        CREATE INDEX tasks_note ON tasks(note_path);
        CREATE INDEX tasks_open ON tasks(checked) WHERE checked = 0;
        CREATE VIRTUAL TABLE search_fts USING fts5(title, body);
        CREATE VIEW note_keys AS
          SELECT winner.note_path, winner.key FROM note_claims winner
          WHERE winner.tier = (SELECT min(best.tier) FROM note_claims best WHERE best.key = winner.key)
            AND winner.note_path = (SELECT min(first.note_path) FROM note_claims first WHERE first.key = winner.key AND first.tier = winner.tier);
        CREATE VIEW backlinks AS
          SELECT k.note_path AS target_path, l.source_path, l.pos_from, l.relation
          FROM links l JOIN note_keys k ON k.key = l.target_key
          JOIN notes source ON source.path = l.source_path AND source.kind != 'template'
          WHERE l.kind = 'wiki' AND l.target_key != '' AND (l.target_path_key IS NULL
            OR NOT EXISTS (SELECT 1 FROM notes t WHERE t.path_key = l.target_path_key AND t.kind != 'template'))
          UNION ALL
          SELECT t.path, l.source_path, l.pos_from, l.relation
          FROM links l JOIN notes t ON t.path_key = l.target_path_key AND t.kind != 'template'
          JOIN notes source ON source.path = l.source_path AND source.kind != 'template'
          WHERE l.target_path_key IS NOT NULL;

        """

    private func remove(_ path: String, from db: SQLite) throws {
        try db.run("DELETE FROM search_fts WHERE rowid = (SELECT id FROM notes WHERE path = ?)", .text(path))
        try db.run("DELETE FROM notes WHERE path = ?", .text(path))
        try db.run("DELETE FROM links WHERE source_path = ?", .text(path))
        for table in ["note_claims", "aliases", "tags", "note_properties", "attachments", "tasks"] {
            try db.run("DELETE FROM \(table) WHERE note_path = ?", .text(path))
        }
    }

    private func save(_ note: IndexedNote, assets: String, file: File, in db: SQLite) throws {
        let path = SQLite.Value.text(note.path)
        try remove(note.path, from: db)
        try db.run(
            "INSERT INTO notes (path, path_key, title, title_key, preview, kind, daily_date, is_private, is_pinned, pinned_order, has_conflict, mtime, size, note_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            path, .text(TextRules.foldPath(note.path)), .text(note.title), .text(TextRules.fold(note.title)), .text(note.preview), .text(note.kind.rawValue),
            .optional(note.day), .int(note.frontmatter.isPrivate ? 1 : 0), .int(note.frontmatter.pin.isPinned ? 1 : 0), note.frontmatter.pin.order.map(SQLite.Value.real) ?? .null, .int(note.hasConflict ? 1 : 0), .int(file.modified), .int(file.size), .optional(note.frontmatter.id))
        let properties = note.properties.map { "\($0.key) \($0.value)" }
        let body = ([note.text, assets] + properties).filter { !$0.isEmpty }.joined(separator: "\n")
        try db.run("INSERT INTO search_fts (rowid, title, body) VALUES (?, ?, ?)", .int(db.lastInserted), .text(note.title), .text(body))
        for claim in note.claims { try db.run("INSERT OR IGNORE INTO note_claims VALUES (?, ?, ?)", path, .text(claim.key), .int(Int64(claim.tier))) }
        for alias in note.aliases { try db.run("INSERT INTO aliases VALUES (?, ?)", path, .text(alias)) }
        for link in note.links {
            try db.run("INSERT INTO links VALUES (?, ?, ?, ?, ?, ?)", path, .text(link.isWiki ? "wiki" : "markdown"), .text(link.key),
                       .optional(link.pathKey), .int(Int64(link.from)), .optional(link.relation))
        }
        for tag in note.tags { try db.run("INSERT INTO tags VALUES (?, ?, ?, ?)", path, .text(tag.name), .text(tag.key), .int(tag.isMember ? 1 : 0)) }
        for property in note.properties { try db.run("INSERT INTO note_properties VALUES (?, ?, ?, ?)", path, .text(property.key), .text(property.value), .text(property.kind)) }
        for asset in note.attachments { try db.run("INSERT INTO attachments VALUES (?, ?)", path, .text(asset)) }
        for task in note.tasks {
            try db.run("INSERT INTO tasks VALUES (?, ?, ?, ?, ?, ?, ?, ?)", path, .int(Int64(task.offset)), .text(task.raw), .text(task.text),
                       .int(task.checked ? 1 : 0), .int(Int64(task.depth)), .int(task.isShared ? 1 : 0), .optional(task.update))
        }
    }

    // MARK: Asking

    /// Rows of the index once it is current, or as it stands for one that
    /// does not wait. Throws when it cannot be read, which says nothing about
    /// the vault.
    func current<T>(_ sql: String, _ values: [SQLite.Value] = [], waits: Bool = true, _ read: (SQLite.Row) -> T) throws -> [T] {
        try repairing {
            try ready(waits: waits)
            return try connection(\.reader).rows(sql, values, read)
        }
    }

    /// There to be asked: once current, or, for one that does not wait, once
    /// the file is open. That one never reads the vault itself: before the
    /// first listing it finds nothing yet, at once.
    private func ready(waits: Bool) throws {
        if waits { try settle() } else if !state.withLockUnchecked({ $0.isOpened }) { try opened() }
    }

    /// `current`, but while many notes are being read it answers from those
    /// saved so far (`isReadingNotes`) rather than wait for the last.
    func standing<T>(_ sql: String, _ values: [SQLite.Value] = [], _ read: (SQLite.Row) -> T) throws -> [T] {
        try repairing {
            if !isReadingNotes { try settle() }
            return try connection(\.reader).rows(sql, values, read)
        }
    }

    /// Notes written since the index last read them.
    var unsettled: Set<String> { state.withLockUnchecked { $0.pending } }

    /// `current`, for what may go without: none when it cannot be read.
    func rows<T>(_ sql: String, _ values: [SQLite.Value] = [], waits: Bool = true, _ read: (SQLite.Row) -> T) -> [T] {
        (try? current(sql, values, waits: waits, read)) ?? []
    }

    /// Rows as the index stands, without waiting for writes under way: for
    /// the main thread.
    func rowsNow<T>(_ sql: String, _ values: [SQLite.Value] = [], _ read: (SQLite.Row) -> T) -> [T] {
        (try? connection(\.glancer).rows(sql, values, read)) ?? []
    }

    /// `ask`, once more on a file made again when the first was damaged, cannot
    /// be read or is no longer the one in its place.
    private func repairing<T>(_ ask: () throws -> T) throws -> T {
        do { return try ask() } catch {
            try queue.sync { try mend(after: error) }
            return try ask()
        }
    }

    /// Runs a search on a connection of its own, so `cancelSearch` stops that
    /// and nothing else. Nil when it was stopped. While many notes are being
    /// read it answers from those saved so far, newest first; one that does
    /// not wait answers from what is saved, once the file is opened, and asks
    /// again when `settled` if the index `isBehind`.
    func search<T>(waits: Bool = true, _ ask: (SQLite) throws -> T) throws -> T? {
        do {
            return try repairing {
                try ready(waits: waits && !isReadingNotes)
                return try ask(connection(\.searcher))
            }
        } catch let error as SQLite.Failure where error.wasInterrupted { return nil }
    }

    /// Many notes are being read: an answer asked for now will grow.
    var isReadingNotes: Bool { state.withLockUnchecked { $0.isReading } }

    func cancelSearch() { state.withLockUnchecked { $0.searcher }?.interrupt() }

    private func connection(_ which: WritableKeyPath<State, SQLite?>) throws -> SQLite {
        try state.withLockUnchecked { state in
            try hold(&state)
            if let open = state[keyPath: which] { return open }
            let db = try SQLite(file, readOnly: true)
            state[keyPath: which] = db
            return db
        }
    }

    /// Keeps every connection on one file.
    private func hold(_ state: inout State) throws {
        guard let found = FileNumber(file), state.holds(found) else { throw Replaced() }
        state.ours = state.ours ?? found
    }
}
