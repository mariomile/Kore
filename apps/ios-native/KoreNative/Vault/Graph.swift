import Foundation
import SQLite3

/// A note that links to another one, with the words around the link.
struct Backlink: Identifiable, Hashable, Sendable {
    let note: NoteSummary
    let context: String
    var id: String { note.id }
}

/// One tag of the vault and how many notes carry it.
struct TagCount: Identifiable, Hashable, Sendable {
    let tag: String
    let count: Int
    var id: String { tag }
}

/// The vault as a graph: who links here, which tags exist. Read from the
/// index Kore keeps (`links`, `note_claims`, `tags`); backlinks fall back to
/// a scan of the files when there is no index.
extension Vault {
    private func openIndex() -> OpaquePointer? {
        let url = root.appendingPathComponent(".kore/index.sqlite")
        var db: OpaquePointer?
        guard FileManager.default.fileExists(atPath: url.path),
              sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        return db
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func date(_ stmt: OpaquePointer?, _ column: Int32) -> Date {
        let raw = Double(sqlite3_column_int64(stmt, column))
        return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
    }

    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String {
        sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
    }

    // MARK: Backlinks

    /// Every other note with a `[[link]]` that resolves to `path`, newest first.
    func backlinks(to path: String, title: String) -> [Backlink] {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let hits = backlinkSources(to: path, stem: stem, title: title) ?? scanBacklinkSources(stem: stem, title: title, excluding: path)
        return hits.map { hit in
            Backlink(note: hit.note, context: linkContext(in: hit.note.path, near: hit.offset, stem: stem, title: title))
        }
    }

    private struct Source { let note: NoteSummary; let offset: Int? }

    /// From the index: the link's target key against every key this note
    /// answers to (title, aliases, file name, daily date: `note_claims`).
    private func backlinkSources(to path: String, stem: String, title: String) -> [Source]? {
        guard let db = openIndex() else { return nil }
        defer { sqlite3_close(db) }
        let claims = """
            SELECT l.source_path, n.title, n.preview, n.mtime, min(l.pos_from)
            FROM links l JOIN notes n ON n.path = l.source_path
            WHERE l.target_key IN (SELECT key FROM note_claims WHERE note_path = ?1) AND l.source_path <> ?1
            GROUP BY l.source_path ORDER BY n.mtime DESC
            """
        // Older indexes have no note_claims: match the file name and title.
        let keys = """
            SELECT l.source_path, n.title, n.preview, n.mtime, min(l.pos_from)
            FROM links l JOIN notes n ON n.path = l.source_path
            WHERE l.target_key IN (lower(?2), lower(?3)) AND l.source_path <> ?1
            GROUP BY l.source_path ORDER BY n.mtime DESC
            """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, claims, -1, &stmt, nil) != SQLITE_OK {
            sqlite3_finalize(stmt)
            stmt = nil
            guard sqlite3_prepare_v2(db, keys, -1, &stmt, nil) == SQLITE_OK else { return nil }
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, path, -1, Self.transient)
        if sqlite3_bind_parameter_count(stmt) >= 3 {
            sqlite3_bind_text(stmt, 2, stem, -1, Self.transient)
            sqlite3_bind_text(stmt, 3, title, -1, Self.transient)
        }
        var sources: [Source] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let source = Self.text(stmt, 0)
            sources.append(Source(
                note: NoteSummary(path: source, title: Self.text(stmt, 1), preview: Self.text(stmt, 2), modified: Self.date(stmt, 3), folder: (source as NSString).deletingLastPathComponent),
                offset: Int(sqlite3_column_int64(stmt, 4))
            ))
        }
        return sources
    }

    /// Without an index: read every note and look for the link by hand.
    private func scanBacklinkSources(stem: String, title: String, excluding path: String) -> [Source] {
        let names = Set([stem, title].map { NSRegularExpression.escapedPattern(for: $0) })
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[(?:"# + names.joined(separator: "|") + #")(?:[#|][^\]]*)?\]\]"#, options: [.caseInsensitive]),
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var sources: [Source] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            guard relative != path, let text = try? String(contentsOf: url, encoding: .utf8),
                  let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { continue }
            let summary = NoteText.summarize(String(text.prefix(4096)), fileName: url.deletingPathExtension().lastPathComponent)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            sources.append(Source(
                note: NoteSummary(path: relative, title: summary.title, preview: summary.preview, modified: modified, folder: (relative as NSString).deletingLastPathComponent),
                offset: match.range.location
            ))
        }
        return sources.sorted { $0.note.modified > $1.note.modified }
    }

    /// The line around the link, as plain words: what the other note says
    /// about this one. The index offset is trusted only if a link sits there.
    private func linkContext(in path: String, near offset: Int?, stem: String, title: String) -> String {
        guard let source = try? read(path) else { return "" }
        let ns = source as NSString
        var line: NSRange?
        if let offset, offset < ns.length {
            let candidate = ns.lineRange(for: NSRange(location: offset, length: 0))
            if ns.substring(with: candidate).contains("[[") { line = candidate }
        }
        if line == nil {
            for name in [stem, title] {
                let found = ns.range(of: "[[" + name, options: .caseInsensitive)
                if found.location != NSNotFound { line = ns.lineRange(for: found); break }
            }
        }
        guard let line else { return "" }
        var text = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "> ", "### ", "## ", "# "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        return String(TaskText.plain(text).prefix(240))
    }

    // MARK: Tags

    /// Every tag with its note count, most used first. Nil without an index.
    func tags() -> [TagCount]? {
        guard let db = openIndex() else { return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT tag, count(DISTINCT note_path) FROM tags GROUP BY tag ORDER BY 2 DESC, 1", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        var tags: [TagCount] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            tags.append(TagCount(tag: Self.text(stmt, 0), count: Int(sqlite3_column_int64(stmt, 1))))
        }
        return tags
    }

    /// The notes carrying `tag`, newest first.
    func notes(tagged tag: String) -> [NoteSummary] {
        guard let db = openIndex() else { return [] }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT DISTINCT n.path, n.title, n.preview, n.mtime
            FROM tags t JOIN notes n ON n.path = t.note_path
            WHERE t.tag = ?1 ORDER BY n.mtime DESC
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, tag, -1, Self.transient)
        var notes: [NoteSummary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let path = Self.text(stmt, 0)
            notes.append(NoteSummary(path: path, title: Self.text(stmt, 1), preview: Self.text(stmt, 2), modified: Self.date(stmt, 3), folder: (path as NSString).deletingLastPathComponent))
        }
        return notes
    }

    // MARK: Pin

    /// Pins or unpins a note the way Kore stores it: `pinned: true` in the
    /// note's frontmatter, so the Mac app and its index agree. Returns the
    /// new file text.
    func setPinned(_ pinned: Bool, path: String) throws -> String {
        let text = try read(path)
        let next = NoteText.settingFrontmatter(text, key: "pinned", value: pinned ? "true" : nil)
        try next.write(to: url(for: path), atomically: true, encoding: .utf8)
        return next
    }
}
