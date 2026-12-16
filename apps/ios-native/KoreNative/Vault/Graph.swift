import Foundation
import SQLite3

/// A note that links to another one, with the words around the link.
struct Backlink: Identifiable, Hashable, Sendable {
    let note: NoteSummary
    let context: String
    /// How many times the source links here (the "Sort by number of mentions" key).
    var mentions = 1
    /// A daily source's day, else when it changed (the "Sort by date" key).
    var date = Date.distantPast
    var id: String { note.id }
}

/// How the incoming backlinks are ordered (core's backlink-sort.ts), kept
/// as `field-direction`: Mac and iPhone label the rows alike.
enum BacklinkSort {
    enum Field: String, CaseIterable { case title, date, mentions
        var label: String {
            switch self {
            case .title: "Sort alphabetically"
            case .date: "Sort by date"
            case .mentions: "Sort by number of mentions"
            }
        }
        /// Each field's natural first direction: A to Z, newest first, most mentioned first.
        var ascending: Bool { self == .title }
    }
    static let initial = "date-desc"

    static func parts(_ sort: String) -> (field: Field, ascending: Bool) {
        let bits = sort.split(separator: "-")
        let field = bits.first.flatMap { Field(rawValue: String($0)) } ?? .date
        return (field, bits.count > 1 ? bits[1] == "asc" : field.ascending)
    }

    /// The sort after picking `field`: the active one flips, another starts in its natural direction.
    static func pick(_ current: String, _ field: Field) -> String {
        let active = parts(current)
        let ascending = active.field == field ? !active.ascending : field.ascending
        return "\(field.rawValue)-\(ascending ? "asc" : "desc")"
    }

    static func sorted(_ links: [Backlink], by sort: String) -> [Backlink] {
        let (field, ascending) = parts(sort)
        return links.sorted { a, b in
            let order: ComparisonResult
            switch field {
            case .title: order = a.note.title.localizedStandardCompare(b.note.title)
            case .date: order = a.date == b.date ? .orderedSame : (a.date < b.date ? .orderedAscending : .orderedDescending)
            case .mentions: order = a.mentions == b.mentions ? .orderedSame : (a.mentions < b.mentions ? .orderedAscending : .orderedDescending)
            }
            // Ties by path, as core's keyset does.
            if order == .orderedSame { return a.note.path < b.note.path }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }
}

/// One tag of the vault and how many notes carry it.
struct TagCount: Identifiable, Hashable, Sendable {
    let tag: String
    let count: Int
    var id: String { tag }
}

/// The vault as a graph: who links here, which tags exist. Read from the
/// index Kore keeps (`links`, `note_claims`, `tags`); backlinks and tags fall
/// back to a scan of the files when there is no index.
extension Vault {
    func openIndex() -> OpaquePointer? {
        let url = root.appendingPathComponent(".kore/index.sqlite")
        var db: OpaquePointer?
        guard FileManager.default.fileExists(atPath: url.path),
              sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        return db
    }

    static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func date(_ stmt: OpaquePointer?, _ column: Int32) -> Date {
        let raw = Double(sqlite3_column_int64(stmt, column))
        return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
    }

    static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String {
        sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
    }

    // MARK: Backlinks

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Every other note with a `[[link]]` that resolves to `path`, newest first.
    /// `among`: the only notes that can link here (from a link map), so
    /// the rest of the vault is not read.
    func backlinks(to path: String, title: String, among: Set<String>? = nil) -> [Backlink] {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var hits: [Source]
        if let among {
            hits = scanBacklinkSources(stem: stem, title: title, excluding: path, only: among)
        } else if let indexed = backlinkSources(to: path, stem: stem, title: title) {
            // Notes the index has not caught up with (born or edited after
            // it was built, synced from elsewhere) are read from disk.
            let fresh = staleForIndex()
            hits = indexed.filter { !fresh.contains($0.note.path) }
                + scanBacklinkSources(stem: stem, title: title, excluding: path, only: fresh)
        } else {
            hits = scanBacklinkSources(stem: stem, title: title, excluding: path)
        }
        // Kore's default backlink sort, date descending: a daily note by its
        // day, anything else by when it changed.
        let day = { (note: NoteSummary) -> Date in
            let name = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            return name.count == 10 ? (Self.dayFormat.date(from: name) ?? note.modified) : note.modified
        }
        hits.sort { day($0.note) > day($1.note) }
        return hits.map { hit in
            Backlink(note: hit.note, context: linkContext(in: hit.note.path, near: hit.offset, stem: stem, title: title),
                     mentions: mentions(in: hit.note.path, stem: stem, title: title), date: day(hit.note))
        }
    }

    /// The `[[links]]` in a source that name this note (file name or title,
    /// any alias text or heading after it); at least one.
    private func mentions(in source: String, stem: String, title: String) -> Int {
        guard let text = try? read(source) else { return 1 }
        let keys = Set([stem, title].filter { !$0.isEmpty }).map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let pattern = try? NSRegularExpression(pattern: "\\[\\[(?:\(keys))(?:[#|^][^\\]]*)?\\]\\]", options: .caseInsensitive) else { return 1 }
        return max(1, pattern.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)))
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
    /// Markdown files the index does not know or that changed on disk since
    /// their indexed version.
    private func staleForIndex() -> Set<String> {
        guard let db = openIndex() else { return [] }
        defer { sqlite3_close(db) }
        var known: [String: Date] = [:]
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT path, mtime FROM notes", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW { known[Self.text(stmt, 0)] = Self.date(stmt, 1) }
        return Set(markdownPaths().filter { file in
            guard let seen = known[file.path] else { return true }
            return file.modified.timeIntervalSince(seen) > 1
        }.map(\.path))
    }

    private func scanBacklinkSources(stem: String, title: String, excluding path: String, only: Set<String>? = nil) -> [Source] {
        if let only, only.isEmpty { return [] }
        let names = Set([stem, title].map { NSRegularExpression.escapedPattern(for: $0) })
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[(?:"# + names.joined(separator: "|") + #")(?:[#|][^\]]*)?\]\]"#, options: [.caseInsensitive]) else { return [] }
        // A few known notes are opened by name; otherwise the vault is walked.
        let urls: AnySequence<URL>
        if let only, only.count < 200 {
            urls = AnySequence(only.sorted().map { root.appendingPathComponent($0) })
        } else if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            urls = AnySequence(walker.lazy.compactMap { $0 as? URL })
        } else {
            return []
        }
        let rootPath = root.standardizedFileURL.path
        let naming = naming
        var sources: [Source] = []
        for url in urls where url.pathExtension.lowercased() == "md" {
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            guard relative != path, only.map({ $0.contains(relative) }) ?? true,
                  let text = try? String(contentsOf: url, encoding: .utf8),
                  let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { continue }
            let summary = NoteText.summarize(String(text.prefix(4096)), fileName: url.deletingPathExtension().lastPathComponent, path: relative, naming: naming)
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
        // As written: the snippet draws its task marker and metadata as chips.
        return String(ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
    }

    // MARK: Tags

    /// Every tag with its note count, most used first: from the index, or
    /// read from the notes themselves when there is none.
    /// `members`: only the notes that are the tag (Kore's tag list and
    /// Types counts), never daily notes; false counts every mention too
    /// (for `#` suggestions).
    func tags(members: Bool = true) -> [TagCount]? {
        let scanned = {
            (members ? self.scanTags(members: true) : self.scanTags())
                .map { TagCount(tag: $0.key, count: $0.value.count) }
                .sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
        }
        guard let db = openIndex() else { return scanned() }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let query = members
            ? "SELECT min(tags.tag), count(DISTINCT tags.note_path) FROM tags JOIN notes ON notes.path = tags.note_path WHERE notes.kind = 'note' AND tags.member = 1 GROUP BY tags.tag_key ORDER BY 2 DESC, 1"
            : "SELECT tag, count(DISTINCT note_path) FROM tags GROUP BY tag ORDER BY 2 DESC, 1"
        // An index older than membership (no `member` column) is read from the notes.
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return members ? scanned() : nil }
        defer { sqlite3_finalize(stmt) }
        var tags: [TagCount] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            tags.append(TagCount(tag: Self.text(stmt, 0), count: Int(sqlite3_column_int64(stmt, 1))))
        }
        return tags
    }

    /// Every tag with the notes carrying it, from the index or a scan: for
    /// counts that must leave some notes out (private ones, for a cloud model).
    func tagPaths() -> [String: Set<String>] {
        guard let db = openIndex() else { return scanTags() }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT tag, note_path FROM tags", -1, &stmt, nil) == SQLITE_OK else { return scanTags() }
        defer { sqlite3_finalize(stmt) }
        var map: [String: Set<String>] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            map[Self.text(stmt, 0), default: []].insert(Self.text(stmt, 1))
        }
        return map
    }

    /// The notes carrying `tag` or a tag nested under it (`work` takes
    /// `work/deep`), newest first.
    func notes(tagged tag: String) -> [NoteSummary] {
        guard let db = openIndex() else {
            let paths = scanTags().filter { $0.key == tag || $0.key.hasPrefix(tag + "/") }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            let naming = naming
            return paths.compactMap { path -> NoteSummary? in
                guard let text = try? read(path) else { return nil }
                let summary = NoteText.summarize(String(text.prefix(4096)), fileName: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, path: path, naming: naming)
                let modified = (try? url(for: path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return NoteSummary(path: path, title: summary.title, preview: summary.preview, modified: modified, folder: (path as NSString).deletingLastPathComponent, pinned: summary.pinned)
            }
            .sorted { $0.modified > $1.modified }
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT DISTINCT n.path, n.title, n.preview, n.mtime
            FROM tags t JOIN notes n ON n.path = t.note_path
            WHERE t.tag = ?1 OR substr(t.tag, 1, length(?1) + 1) = ?1 || '/' ORDER BY n.mtime DESC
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

    /// Without an index: `#tag`s in each note's body (outside code) and its
    /// frontmatter `tags:`, as Kore's tag grammar reads them (a letter, then
    /// letters, digits, `/`, `_`, `-`). Tag -> note paths.
    /// Member tags from the notes themselves, daily notes left out.
    private func scanTags(members: Bool) -> [String: Set<String>] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        let rootPath = root.standardizedFileURL.path
        var map: [String: Set<String>] = [:]
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            guard !Self.isDatedNote(path), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for tag in Self.memberTags(of: text) { map[tag, default: []].insert(path) }
        }
        return map
    }

    /// A daily note (`2026-12-03.md`): never counted in tags.
    static func isDatedNote(_ path: String) -> Bool {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// One note's member tags, as the scan reads them.
    static func memberTags(of text: String) -> Set<String> {
        let (yaml, body) = NoteText.splitFrontmatter(text)
        return Set(TagMembership.memberTags(frontmatter: yaml.map(Self.frontmatterTags) ?? [], body: String(body)))
    }

    /// Tag -> notes from the notes themselves, or nil when an index answers
    /// tag questions (then it is fast enough to ask again).
    func memberTagMapWithoutIndex() -> [String: Set<String>]? {
        if let db = openIndex() { sqlite3_close(db); return nil }
        return scanTags(members: true)
    }

    /// Link target (as written, lowercased, before any `|` or `#`) -> the
    /// notes that link to it; nil when an index answers link questions.
    func linkMapWithoutIndex() -> [String: Set<String>]? {
        if let db = openIndex() { sqlite3_close(db); return nil }
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        let rootPath = root.standardizedFileURL.path
        var map: [String: Set<String>] = [:]
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("[[") else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            for target in Self.linkTargets(text) { map[target, default: []].insert(path) }
        }
        return map
    }

    private static let wikiLink = try! NSRegularExpression(pattern: #"\[\[([^\]|#\n]+)"#)

    /// The `[[targets]]` a note links to, lowercased.
    static func linkTargets(_ text: String) -> Set<String> {
        let ns = text as NSString
        return Set(wikiLink.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased() })
    }

    private func scanTags() -> [String: Set<String>] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        let rootPath = root.standardizedFileURL.path
        let inline = try! NSRegularExpression(pattern: #"(?:^|[\s(\[])#(\p{L}[\p{L}\p{N}_/-]*)"#)
        var map: [String: Set<String>] = [:]
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            let (yaml, body) = NoteText.splitFrontmatter(text)
            var found = Set<String>()
            if let yaml { found.formUnion(Self.frontmatterTags(yaml)) }
            var fenced = false
            for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); continue }
                if fenced { continue }
                // Inline code spans are not tags.
                let plain = String(line).replacingOccurrences(of: #"`[^`]*`"#, with: "", options: .regularExpression)
                let ns = plain as NSString
                for match in inline.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
                    found.insert(ns.substring(with: match.range(at: 1)))
                }
            }
            for tag in found { map[tag, default: []].insert(path) }
        }
        return map
    }

    /// `tags: [a, b]`, `tags: a b`, or a `- a` list under `tags:`.
    private static func frontmatterTags(_ yaml: String) -> [String] {
        var tags: [String] = []
        var inList = false
        for raw in yaml.split(separator: "\n") {
            let line = String(raw)
            if line.hasPrefix("tags:") {
                let value = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " []"))
                if value.isEmpty { inList = true; continue }
                tags += value.split(whereSeparator: { $0 == "," || $0 == " " }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'#")) }
                inList = false
            } else if inList, line.trimmingCharacters(in: .whitespaces).hasPrefix("- ") {
                tags.append(line.trimmingCharacters(in: .whitespaces).dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: " \"'#")))
            } else {
                inList = false
            }
        }
        return tags.filter { !$0.isEmpty }
    }

    // MARK: Pin

    /// Pins or unpins a note the way Kore stores it: `pinned: true` in the
    /// note's frontmatter, so the Mac app and its index agree. Returns the
    /// new file text.
    func setPinned(_ pinned: Bool, path: String) throws -> String {
        let text = try read(path)
        let next = NoteText.settingFrontmatter(text, key: "pinned", value: pinned ? "true" : nil)
        try next.write(to: url(for: path), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: path))
        return next
    }
}
