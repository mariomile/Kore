import Foundation
import SQLite3

/// Full-text search over the index's `search_fts` (FTS5, title and body),
/// best match first, the matching words as the row preview.
///
/// One connection for the app's life, so SQLite's page cache stays warm
/// between keystrokes, and serialized, so `cancel()` can stop the query in
/// flight (`sqlite3_interrupt`) and the next one runs right after it.
final class SearchIndex: @unchecked Sendable {
    let db: OpaquePointer

    /// Nil without an index: the caller falls back to filtering the list.
    init?(root: URL) {
        let url = root.appendingPathComponent(".kore/index.sqlite")
        var handle: OpaquePointer?
        guard FileManager.default.fileExists(atPath: url.path),
              sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            return nil
        }
        db = handle
        // Reads go through the OS page cache instead of being copied into
        // SQLite's own.
        sqlite3_exec(db, "PRAGMA mmap_size = 1073741824", nil, nil, nil)
    }

    deinit { sqlite3_close(db) }

    /// Asks the system to read the index into memory ahead of the first
    /// query, as the search field opens: a query then takes 4 ms instead of
    /// 12. Returns at once; the first 64 MB at most.
    static func warm(root: URL) {
        let file = open(root.appendingPathComponent(".kore/index.sqlite").path, O_RDONLY)
        guard file >= 0 else { return }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { return }
        var ahead = radvisory(ra_offset: 0, ra_count: Int32(min(info.st_size, 64 << 20)))
        _ = fcntl(file, F_RDADVISE, &ahead)
    }

    /// Stops the running query; it returns what it had (nil), quickly.
    func cancel() { sqlite3_interrupt(db) }

    /// Whole words match exactly. Only the word being typed (the last one)
    /// matches as a prefix, and only from three letters: a one-letter prefix
    /// like `d*` walks most of the index (2 s on a 425 MB vault).
    static func matchExpression(_ query: String) -> String? {
        let words = query.split(whereSeparator: { $0.isWhitespace })
            .map { $0.replacingOccurrences(of: "\"", with: "") }
            .filter { !$0.isEmpty }
        guard let last = words.last else { return nil }
        let quoted = words.map { "\"" + $0 + "\"" }
        let tail = last.count >= 3 ? quoted.last! + "*" : quoted.last!
        return (quoted.dropLast() + [tail]).joined(separator: " ")
    }

    /// The body starts with the note's H1, already shown as the row title:
    /// drop it from the snippet so the preview starts with new words.
    static func preview(_ snippet: String, title: String) -> String {
        guard !title.isEmpty, snippet.hasPrefix(title) else { return snippet }
        return String(snippet.dropFirst(title.count)).trimmingCharacters(in: .whitespaces)
    }

    func search(_ query: String, limit: Int = 100) -> [NoteSummary]? {
        guard let match = Self.matchExpression(query) else { return [] }
        // `ORDER BY rank` lets FTS5 sort the matches itself and build a
        // snippet only for the rows it returns. With the snippet in a query
        // ordered by a bm25() expression, SQLite built one for every match
        // before sorting (2,767 for "product*"), reading each note's text
        // from disk: that, not the inverted index, was the 1.5 s first query.
        let sql = """
            SELECT f.path, n.title, snippet(search_fts, 2, '', '', '…', 16), n.mtime
            FROM search_fts f JOIN notes n ON n.path = f.path
            WHERE search_fts MATCH ?1 AND rank MATCH 'bm25(0.0, 8.0, 1.0)'
            ORDER BY rank LIMIT ?2
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, match, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var notes: [NoteSummary] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { return notes }
            guard step == SQLITE_ROW else { return nil } // interrupted or failed
            let path = String(cString: sqlite3_column_text(stmt, 0))
            let raw = Double(sqlite3_column_int64(stmt, 3))
            let title = String(cString: sqlite3_column_text(stmt, 1))
            notes.append(NoteSummary(
                path: path,
                title: title,
                preview: Self.preview(sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "", title: title),
                modified: Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw),
                folder: (path as NSString).deletingLastPathComponent
            ))
        }
    }
}
