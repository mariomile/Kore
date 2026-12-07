import Foundation
import SQLite3

/// Runs a parsed search query (`ParsedSearchQuery`) over Kore's index, as
/// `packages/core/src/indexing/filtered-search.ts` does: the free text and
/// quoted phrases go to full-text search, every other token becomes a
/// predicate on `notes`, `tags`, `note_properties` and the `backlinks` view.
extension SearchIndex {
    private enum Arg { case text(String), int(Int64) }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Folds `value` like the index does for paths: NFC, ASCII lower case.
    private static func foldedPath(_ value: String) -> String {
        String(value.precomposedStringWithCanonicalMapping.map { $0.isASCII ? Character($0.lowercased()) : $0 })
    }

    /// Wraps `term` as an FTS5 string literal.
    private static func literal(_ term: String) -> String {
        "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Nil when the index failed (interrupted, no such table): the caller
    /// falls back to the in-memory filter.
    func filtered(_ parsed: ParsedSearchQuery, limit: Int = 100) -> [NoteSummary]? {
        let filters = parsed.filters
        var args: [Arg] = []
        func bind(_ value: String) -> String { args.append(.text(value)); return "?\(args.count)" }
        func bind(_ value: Int64) -> String { args.append(.int(value)); return "?\(args.count)" }

        var conditions = ["n.kind NOT IN ('template', 'tag')"]

        // Link filters name a note; one that resolves to nothing matches nothing.
        if let target = filters.linksTo {
            guard let path = resolve(target) else { return [] }
            conditions.append("EXISTS (SELECT 1 FROM backlinks b WHERE b.source_path = n.path AND b.target_path = \(bind(path)))")
        }
        if let source = filters.linkedFrom {
            guard let path = resolve(source) else { return [] }
            conditions.append("EXISTS (SELECT 1 FROM backlinks b WHERE b.target_path = n.path AND b.source_path = \(bind(path)))")
        }

        for tag in filters.tags {
            conditions.append("EXISTS (SELECT 1 FROM tags t WHERE t.note_path = n.path AND \(tagMatch("t.tag_key", tag, bind)))")
        }
        for tag in filters.excludedTags {
            conditions.append("NOT EXISTS (SELECT 1 FROM tags t WHERE t.note_path = n.path AND \(tagMatch("t.tag_key", tag, bind)))")
        }
        if filters.dailyOnly { conditions.append("n.daily_date IS NOT NULL") }
        if filters.pinnedOnly { conditions.append("n.is_pinned = 1") }

        // The index stores seconds or milliseconds; compare in milliseconds.
        let modified = "(CASE WHEN n.mtime > 100000000000 THEN n.mtime ELSE n.mtime * 1000 END)"
        if let after = filters.updatedAfter { conditions.append("\(modified) >= \(bind(Int64(after.timeIntervalSince1970 * 1000)))") }
        if let before = filters.updatedBefore { conditions.append("\(modified) < \(bind(Int64(before.timeIntervalSince1970 * 1000)))") }

        for property in filters.properties {
            guard let value = property.value else {
                conditions.append("EXISTS (SELECT 1 FROM note_properties p WHERE p.note_path = n.path AND p.key = \(bind(property.key)))")
                continue
            }
            // A scalar, a multi-select entry (the stored JSON list), or a relation's [[value]].
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            conditions.append("""
                EXISTS (SELECT 1 FROM note_properties p WHERE p.note_path = n.path AND p.key = \(bind(property.key)) AND (
                    lower(p.value) = lower(\(bind(value)))
                    OR lower(p.value) = lower(\(bind("[[\(value)]]")))
                    OR (p.value_type = 'list' AND lower(p.value) LIKE lower(\(bind("%\"\(escaped)\"%"))) ESCAPE '\\')
                    OR lower(p.value) LIKE lower(\(bind("[[\(escaped)|%"))) ESCAPE '\\'))
                """)
        }

        let fileName = "replace(n.path_key, rtrim(n.path_key, replace(n.path_key, '/', '')), '')"
        for path in filters.paths { conditions.append("instr(n.path_key, \(bind(Self.foldedPath(path)))) > 0") }
        for path in filters.excludedPaths { conditions.append("instr(n.path_key, \(bind(Self.foldedPath(path)))) = 0") }
        for file in filters.files { conditions.append("instr(\(fileName), \(bind(Self.foldedPath(file)))) > 0") }
        for file in filters.excludedFiles { conditions.append("instr(\(fileName), \(bind(Self.foldedPath(file)))) = 0") }

        // Exclusions: notes whose title or body holds the word (as a prefix) or phrase.
        let excluded = filters.excludedTerms.filter(ParsedSearchQuery.isTokenizable).map { Self.literal($0) + "*" }
            + filters.excludedPhrases.map(Self.literal)
        if !excluded.isEmpty {
            let any = excluded.joined(separator: " OR ")
            conditions.append("n.path NOT IN (SELECT path FROM search_fts WHERE search_fts MATCH \(bind("title : (\(any)) OR body : (\(any))")))")
        }

        var match = [Self.matchExpression(parsed.text)].compactMap { $0 }
        if !filters.phrases.isEmpty {
            match.append(filters.phrases.map { "(title : \(Self.literal($0)) OR body : \(Self.literal($0)))" }.joined(separator: " AND "))
        }

        let sql: String
        if match.isEmpty {
            // No words: the filtered list, newest first.
            sql = "SELECT n.path, n.title, n.preview, n.mtime, n.is_pinned FROM notes n WHERE \(conditions.joined(separator: " AND ")) ORDER BY n.mtime DESC, n.path LIMIT \(limit)"
        } else {
            let expression = match.count == 1 ? match[0] : match.map { "(\($0))" }.joined(separator: " AND ")
            sql = """
                SELECT f.path, n.title, snippet(search_fts, 2, '', '', '…', 16), n.mtime, n.is_pinned
                FROM search_fts f JOIN notes n ON n.path = f.path
                WHERE search_fts MATCH \(bind(expression)) AND rank MATCH 'bm25(0.0, 8.0, 1.0)' AND \(conditions.joined(separator: " AND "))
                ORDER BY rank LIMIT \(limit)
                """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        for (index, arg) in args.enumerated() {
            switch arg {
            case .text(let value): sqlite3_bind_text(stmt, Int32(index + 1), value, -1, Self.transient)
            case .int(let value): sqlite3_bind_int64(stmt, Int32(index + 1), value)
            }
        }
        var notes: [NoteSummary] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { return notes }
            guard step == SQLITE_ROW else { return nil }
            let path = String(cString: sqlite3_column_text(stmt, 0))
            let title = String(cString: sqlite3_column_text(stmt, 1))
            let preview = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let raw = Double(sqlite3_column_int64(stmt, 3))
            notes.append(NoteSummary(
                path: path,
                title: title,
                preview: match.isEmpty ? preview : Self.preview(preview, title: title),
                modified: Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw),
                folder: (path as NSString).deletingLastPathComponent,
                pinned: sqlite3_column_int(stmt, 4) != 0
            ))
        }
    }

    /// The tag itself or one nested under it (`type` also finds `type/person`):
    /// every `type/…` key sorts between `type/` and `type0`.
    private func tagMatch(_ column: String, _ tag: String, _ bind: (String) -> String) -> String {
        "(\(column) = \(bind(tag)) OR (\(column) >= \(bind(tag + "/")) AND \(column) < \(bind(tag + "0"))))"
    }

    /// The note a `links:` or `linked-from:` target names: a title, an
    /// alias, a file name or a day, folded like the index's note keys.
    private func resolve(_ target: String) -> String? {
        let key = target.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var stmt: OpaquePointer?
        guard !key.isEmpty, sqlite3_prepare_v2(db, "SELECT note_path FROM note_keys WHERE key = ?1", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, Self.transient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return String(cString: sqlite3_column_text(stmt, 0))
    }
}

extension VaultStore {
    /// The same filters over the notes in memory, for a vault without an
    /// index. Words match a note's title, opening lines and folder; a
    /// `prop:` filter needs the index and matches nothing here.
    func filteredWithoutIndex(_ parsed: ParsedSearchQuery) async -> [NoteSummary] {
        let f = parsed.filters
        guard f.properties.isEmpty else { return [] }
        let vault = self.vault, layout = daily

        var tagged: [String: Set<String>] = [:]
        if !f.tags.isEmpty || !f.excludedTags.isEmpty {
            let raw = await Task.detached(priority: .userInitiated) { vault.tagPaths() }.value
            tagged = Dictionary(raw.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { $0.union($1) })
        }
        func carrying(_ tag: String) -> Set<String> {
            tagged.filter { $0.key == tag || $0.key.hasPrefix(tag + "/") }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        }

        func note(named target: String) -> NoteSummary? {
            notes.first { $0.title.caseInsensitiveCompare(target) == .orderedSame || (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension.caseInsensitiveCompare(target) == .orderedSame }
        }
        var linkedTo: Set<String>?, linkedFrom: Set<String>?
        if let target = f.linksTo {
            guard let found = note(named: target) else { return [] }
            linkedTo = Set(await backlinks(to: found).map(\.note.path))
        }
        if let source = f.linkedFrom {
            guard let found = note(named: source) else { return [] }
            let path = found.path
            linkedFrom = await Task.detached(priority: .userInitiated) { vault.outgoingLinks(of: path) }.value
        }

        let words = parsed.text.split(separator: " ").map(String.init)
        let required = f.tags.map(carrying), banned = f.excludedTags.map(carrying)
        return notes.filter { note in
            let path = note.path.lowercased(), name = (path as NSString).lastPathComponent
            return words.allSatisfy { note.matches($0) }
                && f.phrases.allSatisfy { note.matches($0) }
                && !f.excludedTerms.contains { note.matches($0) }
                && !f.excludedPhrases.contains { note.matches($0) }
                && required.allSatisfy { $0.contains(note.path) }
                && !banned.contains { $0.contains(note.path) }
                && (!f.dailyOnly || TaskDates.daily(note.path, layout: layout) != nil)
                && (!f.pinnedOnly || note.pinned)
                && (linkedTo.map { $0.contains(note.path) } ?? true)
                && (linkedFrom.map { $0.contains(note.path) } ?? true)
                && (f.updatedAfter.map { note.modified >= $0 } ?? true)
                && (f.updatedBefore.map { note.modified < $0 } ?? true)
                && f.paths.allSatisfy { path.contains($0.lowercased()) }
                && !f.excludedPaths.contains { path.contains($0.lowercased()) }
                && f.files.allSatisfy { name.contains($0.lowercased()) }
                && !f.excludedFiles.contains { name.contains($0.lowercased()) }
        }
    }
}
