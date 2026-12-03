import Foundation
import SQLite3

/// One row of the note list.
struct NoteSummary: Identifiable, Hashable, Sendable {
    /// Vault-relative path, `/`-separated: the note's identity, as in Kore.
    let path: String
    var title: String
    var preview: String
    var modified: Date
    var folder: String

    var id: String { path }
}

/// The vault on disk: a folder of plain Markdown, exactly what the Tauri app
/// and Obsidian open. The prototype reads and writes files directly; when the
/// vault already carries Kore's index (`.kore/index.sqlite`, written by the
/// Rust index-store) the list comes from it instead of a folder walk.
struct Vault: Sendable {
    let root: URL

    /// `-KoreVaultPath /some/folder` (a launch argument, so the harness can point
    /// both apps at the same copy of a vault), else `Documents/Vault`.
    static func resolve() -> Vault {
        if let path = UserDefaults.standard.string(forKey: "KoreVaultPath"), !path.isEmpty {
            return Vault(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let root = documents.appendingPathComponent("Vault", isDirectory: true)
        let vault = Vault(root: root)
        vault.seedIfEmpty()
        return vault
    }

    // MARK: List

    enum ListSource: String, Sendable { case index, walk }

    func listNotes() -> (notes: [NoteSummary], source: ListSource) {
        if let indexed = listFromIndex(), !indexed.isEmpty {
            return (indexed, .index)
        }
        return (listByWalking(), .walk)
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
        let withKind = "SELECT path, title, preview, mtime FROM notes WHERE kind = 'note' ORDER BY mtime DESC"
        let plain = "SELECT path, title, preview, mtime FROM notes ORDER BY mtime DESC"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, withKind, -1, &stmt, nil) != SQLITE_OK {
            sqlite3_finalize(stmt)
            stmt = nil
            guard sqlite3_prepare_v2(db, plain, -1, &stmt, nil) == SQLITE_OK else { return nil }
        }
        defer { sqlite3_finalize(stmt) }
        var notes: [NoteSummary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let path = String(cString: sqlite3_column_text(stmt, 0))
            guard path.hasSuffix(".md") else { continue }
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
                folder: Self.folder(of: path)
            ))
        }
        return notes
    }

    /// Full-text search over the index's `search_fts` (FTS5, title and body),
    /// best match first, the matching words as the row preview. Nil without
    /// an index: the caller falls back to filtering the list.
    func search(_ query: String, limit: Int = 100) -> [NoteSummary]? {
        let terms = query.split(whereSeparator: { $0.isWhitespace })
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"*" }
        guard !terms.isEmpty else { return [] }
        let dbURL = root.appendingPathComponent(".kore/index.sqlite")
        var db: OpaquePointer?
        guard FileManager.default.fileExists(atPath: dbURL.path),
              sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT f.path, n.title, snippet(search_fts, 2, '', '', '…', 16), n.mtime
            FROM search_fts f JOIN notes n ON n.path = f.path
            WHERE search_fts MATCH ?1 ORDER BY bm25(search_fts, 0, 8, 1) LIMIT ?2
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let match = terms.joined(separator: " ")
        sqlite3_bind_text(stmt, 1, match, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var notes: [NoteSummary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let path = String(cString: sqlite3_column_text(stmt, 0))
            let raw = Double(sqlite3_column_int64(stmt, 3))
            notes.append(NoteSummary(
                path: path,
                title: String(cString: sqlite3_column_text(stmt, 1)),
                preview: sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "",
                modified: Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw),
                folder: Self.folder(of: path)
            ))
        }
        return notes
    }

    /// Without an index: walk the folder, title from the file name, then refine
    /// titles and previews from the first 4 KB of each file, in parallel.
    private func listByWalking() -> [NoteSummary] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [(URL, Date)] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            files.append((url, values?.contentModificationDate ?? .distantPast))
        }
        var notes = [NoteSummary?](repeating: nil, count: files.count)
        let rootPath = root.standardizedFileURL.path
        notes.withUnsafeMutableBufferPointer { out in
            let buffer = out
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                let (url, modified) = files[i]
                let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
                let head = Self.readHead(url)
                let parsed = NoteText.summarize(head, fileName: url.deletingPathExtension().lastPathComponent)
                buffer[i] = NoteSummary(path: path, title: parsed.title, preview: parsed.preview, modified: modified, folder: Self.folder(of: path))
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

    // MARK: Read and write

    func url(for path: String) -> URL { root.appendingPathComponent(path) }

    func read(_ path: String) throws -> String {
        try String(contentsOf: url(for: path), encoding: .utf8)
    }

    enum SaveOutcome: Sendable { case saved, conflictCopy(String) }

    /// Atomic write with Kore's compare-before-write rule (#437): when the file
    /// on disk is no longer the text this editor loaded, another writer (sync,
    /// the Mac, an agent) got there first, so the edit goes to a conflict copy
    /// next to the note instead of overwriting theirs.
    func save(_ text: String, to path: String, base: String) throws -> SaveOutcome {
        let target = url(for: path)
        let onDisk = try? String(contentsOf: target, encoding: .utf8)
        if let onDisk, onDisk != base, onDisk != text {
            let stem = target.deletingPathExtension().lastPathComponent
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let copy = target.deletingLastPathComponent().appendingPathComponent("\(stem) (conflict \(stamp)).md")
            try text.write(to: copy, atomically: true, encoding: .utf8)
            return .conflictCopy(copy.lastPathComponent)
        }
        // A daily note's folder may not exist yet: the first keystroke creates both.
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        return .saved
    }

    /// A new note in the vault root, named like Kore names untitled notes.
    func createNote() throws -> String {
        var name = "Untitled.md"
        var n = 2
        while FileManager.default.fileExists(atPath: url(for: name).path) {
            name = "Untitled \(n).md"
            n += 1
        }
        try "# ".write(to: url(for: name), atomically: true, encoding: .utf8)
        return name
    }

    // MARK: First launch

    private func seedIfEmpty() {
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
        let welcome = """
        # Welcome to Kore Native

        This is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.

        - [ ] Open a note, type, and go back
        - [x] Every change is saved to the vault on disk
        - Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac

        > Speed first: the list, the editor and the save are all native.
        """
        try? welcome.write(to: root.appendingPathComponent("Welcome.md"), atomically: true, encoding: .utf8)
        try? "# Ideas\n\nA place for loose thoughts.\n".write(to: root.appendingPathComponent("Ideas.md"), atomically: true, encoding: .utf8)
    }
}
