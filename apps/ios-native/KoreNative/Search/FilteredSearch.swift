import Foundation

/// Runs a search over the vault's index, as
/// `packages/core/src/indexing/filtered-search.ts` does: words and quoted
/// phrases go to full-text search (every word may be the start of one), every
/// other token becomes a predicate on the notes, their tags, properties and
/// links. A title that says the words comes before a body that does, and a
/// note that says them as typed, side by side, before one that says them
/// close together, and that before one that has them scattered.
extension Vault {
    /// The notes `query` finds, best first.
    func search(_ query: String, limit: Int = 20) -> [NoteSummary] {
        let parsed = ParsedSearchQuery.parse(query)
        while true {
            if let found = search(parsed, limit: limit) { return found }
        }
    }

    /// Nil when it was stopped (`VaultIndex.cancelSearch`).
    func search(_ query: ParsedSearchQuery, limit: Int = 100) -> [NoteSummary]? {
        guard !query.text.isEmpty || query.filtered else { return [] }
        // A widget's note picker has no index: names and first lines do.
        guard let index else { return Array(listNotes().filter { $0.matches(query.text) }.prefix(limit)) }
        do {
            return try index.search { db in
                var search = VaultSearch(query, limit: limit)
                return try search.run(in: db)
            }
        } catch {
            print("[kore-native] search_failed \(error)")
            return []
        }
    }
}

/// One search, worded for SQLite.
struct VaultSearch {
    private let query: ParsedSearchQuery
    private let limit: Int
    private var values: [SQLite.Value] = []

    /// How many notes, best first, say the words around the match. Each is
    /// read whole for it, and the other searches wait: the rest keep their preview.
    private static let snippetLimit = 100

    init(_ query: ParsedSearchQuery, limit: Int) {
        self.query = query
        self.limit = limit
    }

    private mutating func bind(_ value: String) -> String { values.append(.text(value)); return "?\(values.count)" }
    private mutating func bind(_ value: Int64) -> String { values.append(.int(value)); return "?\(values.count)" }

    mutating func run(in db: SQLite) throws -> [NoteSummary] {
        guard let conditions = try conditions(in: db) else { return [] }
        let notes = "SELECT \(NoteSummary.columns), n.title_key, n.id FROM notes n WHERE \(conditions.joined(separator: " AND "))"
        let terms = Self.terms(query.text), phrases = query.filters.phrases
        guard let match = Self.joined([Self.match(terms), Self.match(phrases: phrases)], "AND") else {
            // No words: what the filters leave, newest first.
            return try db.rows("\(notes) ORDER BY n.mtime DESC, n.path LIMIT \(limit)", values) { NoteSummary($0) }
        }
        let body = Self.joined([Self.bodyMatch(terms), phrases.isEmpty ? nil : "body : (\(phrases.map(Self.quoted).joined(separator: " OR ")))"], "OR") ?? match
        let titleText = query.text.isEmpty ? phrases.joined(separator: " ") : query.text
        let matched = bind(match), matchedBody = bind(body), titleKey = bind(TextRules.fold(titleText))
        let needles = Self.terms(titleText).map { term in
            let key = TextRules.fold(term)
            return "instr(' ' || f.title_key, \(bind(key.unicodeScalars.contains(where: Self.isUnsegmented) ? key : " " + key))) > 0"
        }
        let titleSaysAll = needles.isEmpty ? "0" : "(\(needles.joined(separator: " AND ")))"
        // The words as typed, in a row, then the same words close together: a
        // quote from a long note finds it before the short ones that hold
        // those words apart, which bm25 favors.
        let closest = Self.closest(terms)
        let bodyTiers = closest.enumerated().map { tier, words in
            "WHEN f.id IN (SELECT rowid FROM search_fts WHERE search_fts MATCH \(bind(words))) THEN \(3 + tier)"
        }.joined(separator: " ")
        let found = try db.rows("""
            WITH lexical AS MATERIALIZED (SELECT rowid AS id, bm25(search_fts, 10.0, 1.0) AS rank FROM search_fts WHERE search_fts MATCH \(matched)),
              body_hits AS MATERIALIZED (SELECT rowid AS id FROM search_fts WHERE search_fts MATCH \(matchedBody)),
              f AS (\(notes))
            SELECT f.path, f.title, f.preview, f.mtime, f.is_pinned, f.pinned_order, lexical.id
            FROM f LEFT JOIN lexical ON lexical.id = f.id LEFT JOIN body_hits ON body_hits.id = lexical.id
            WHERE lexical.id IS NOT NULL OR \(titleSaysAll)
            ORDER BY CASE WHEN f.title_key = \(titleKey) THEN 0 WHEN instr(f.title_key, \(titleKey)) = 1 THEN 1 WHEN \(titleSaysAll) THEN 2
                \(bodyTiers) ELSE \(3 + closest.count) END,
              CASE WHEN body_hits.id IS NOT NULL OR NOT \(titleSaysAll) THEN coalesce(lexical.rank, 0) ELSE 0 END,
              f.is_pinned DESC, f.mtime DESC, f.path
            LIMIT \(limit)
            """, values) { (note: NoteSummary($0), id: $0.int(6)) }

        // The words around the match. A note shows where it says them
        // closest, and is read once.
        var words: [Int64: String] = [:]
        for (match, cut) in closest.map({ ("body : \($0)", true) }) + [(match, false)] {
            let left = found.prefix(Self.snippetLimit).filter { $0.id != 0 && words[$0.id] == nil }
            guard !left.isEmpty else { break }
            let titles = Dictionary(uniqueKeysWithValues: left.map { ($0.id, $0.note.title) })
            let snippets = try db.rows("""
                SELECT rowid, snippet(search_fts, 1, char(1), '', '…', 16) FROM search_fts
                WHERE search_fts MATCH ? AND +rowid IN (\(titles.keys.map(String.init).joined(separator: ",")))
                """, [.text(match)]) { (id: $0.int(0), text: $0.text(1)) }
            for (id, text) in snippets {
                words[id] = SearchSnippet.bodyWords(cut ? SearchSnippet.fromMatch(text) : text, title: titles[id] ?? "")
            }
        }
        return found.map { note, id in
            guard let snippet = words[id] else { return note }
            var note = note
            note.preview = snippet
            return note
        }
    }

    // MARK: Filters

    /// Nil when a link filter names no note: it matches nothing.
    private mutating func conditions(in db: SQLite) throws -> [String]? {
        let filters = query.filters
        var conditions = ["n.kind NOT IN ('template', 'tag')"]

        if let target = filters.linksTo {
            guard let path = try Self.note(named: target, in: db) else { return nil }
            conditions.append("EXISTS (SELECT 1 FROM backlinks b WHERE b.source_path = n.path AND b.target_path = \(bind(path)))")
        }
        if let source = filters.linkedFrom {
            guard let path = try Self.note(named: source, in: db) else { return nil }
            conditions.append("EXISTS (SELECT 1 FROM backlinks b WHERE b.target_path = n.path AND b.source_path = \(bind(path)))")
        }
        for tag in filters.tags { conditions.append("EXISTS \(carrying(tag))") }
        for tag in filters.excludedTags { conditions.append("NOT EXISTS \(carrying(tag))") }
        if filters.dailyOnly { conditions.append("n.daily_date IS NOT NULL") }
        if filters.pinnedOnly { conditions.append("n.is_pinned = 1") }
        if let after = filters.updatedAfter { conditions.append("n.mtime >= \(bind(Int64(after.timeIntervalSince1970 * 1000)))") }
        if let before = filters.updatedBefore { conditions.append("n.mtime < \(bind(Int64(before.timeIntervalSince1970 * 1000)))") }

        for property in filters.properties {
            guard let value = property.value else {
                conditions.append("EXISTS (SELECT 1 FROM note_properties p WHERE p.note_path = n.path AND p.key = \(bind(property.key)))")
                continue
            }
            // A scalar, a multi-select entry (the stored JSON list), or a relation's [[value]].
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            let holds = """
                EXISTS (SELECT 1 FROM note_properties p WHERE p.note_path = n.path AND p.key = \(bind(property.key)) AND (
                    lower(p.value) = lower(\(bind(value)))
                    OR lower(p.value) = lower(\(bind("[[\(value)]]")))
                    OR (p.value_type = 'list' AND lower(p.value) LIKE lower(\(bind("%\"\(escaped)\"%"))) ESCAPE '\\')
                    OR lower(p.value) LIKE lower(\(bind("[[\(escaped)|%"))) ESCAPE '\\'))
                """
            // A type is a tag in Kore, a `type:` line in other apps: `[type:book]` finds both.
            let type = property.key.lowercased() == "type" ? TextRules.fold(value.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) : ""
            conditions.append(type.isEmpty ? holds : "(\(holds) OR EXISTS \(carrying(type, asMember: true)) OR EXISTS \(carrying("type/" + type, asMember: true)))")
        }

        let fileName = "replace(n.path_key, rtrim(n.path_key, replace(n.path_key, '/', '')), '')"
        for path in filters.paths { conditions.append("instr(n.path_key, \(bind(TextRules.foldPath(path)))) > 0") }
        for path in filters.excludedPaths { conditions.append("instr(n.path_key, \(bind(TextRules.foldPath(path)))) = 0") }
        for file in filters.files { conditions.append("instr(\(fileName), \(bind(TextRules.foldPath(file)))) > 0") }
        for file in filters.excludedFiles { conditions.append("instr(\(fileName), \(bind(TextRules.foldPath(file)))) = 0") }

        if let phrases = Self.match(phrases: filters.phrases) {
            conditions.append("n.id IN (SELECT rowid FROM search_fts WHERE search_fts MATCH \(bind(phrases)))")
        }
        let excluded = filters.excludedTerms.filter(ParsedSearchQuery.isTokenizable).map { Self.quoted($0) + "*" }
            + filters.excludedPhrases.filter(ParsedSearchQuery.isTokenizable).map(Self.quoted)
        if !excluded.isEmpty {
            let any = excluded.joined(separator: " OR ")
            conditions.append("n.id NOT IN (SELECT rowid FROM search_fts WHERE search_fts MATCH \(bind("title : (\(any)) OR body : (\(any))")))")
        }
        return conditions
    }

    /// The tag itself or one nested under it: every `type/…` key sorts
    /// between `type/` and `type0`.
    private mutating func carrying(_ tag: String, asMember: Bool = false) -> String {
        "(SELECT 1 FROM tags t WHERE t.note_path = n.path\(asMember ? " AND t.member = 1" : "") AND (t.tag_key = \(bind(tag)) OR (t.tag_key >= \(bind(tag + "/")) AND t.tag_key < \(bind(tag + "0")))))"
    }

    private static func note(named target: String, in db: SQLite) throws -> String? {
        guard let key = NoteReference.wiki(target)?.key, !key.isEmpty else { return nil }
        return try db.rows("SELECT note_path FROM note_keys WHERE key = ?", [.text(key)]) { $0.text(0) }.first
    }

    // MARK: Words (search-query.ts)

    /// The words full-text search can see, or all of them when it sees none.
    private static func terms(_ text: String) -> [String] {
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let seen = terms.filter(ParsedSearchQuery.isTokenizable)
        return seen.isEmpty ? terms : seen
    }

    private static func quoted(_ term: String) -> String { "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    private static func match(_ terms: [String]) -> String? {
        if terms.isEmpty { return nil }
        guard terms.contains(where: ParsedSearchQuery.isTokenizable) else { return terms.map(quoted).joined(separator: " ") }
        return terms.map { "(title : \(quoted($0))* OR body : \(quoted($0))*)" }.joined(separator: " AND ")
    }

    private static func bodyMatch(_ terms: [String]) -> String? {
        if terms.isEmpty { return nil }
        guard terms.contains(where: ParsedSearchQuery.isTokenizable) else { return "body : (\(terms.map(quoted).joined(separator: " ")))" }
        return "body : (\(terms.map { quoted($0) + "*" }.joined(separator: " OR ")))"
    }

    /// How two words or more may stand in a note, closest first: in a row as
    /// typed, then in any order with up to ten others between them. The last
    /// is still being typed. Empty for one word, which the other tiers already
    /// rank.
    private static func closest(_ terms: [String]) -> [String] {
        let words = terms.filter(ParsedSearchQuery.isTokenizable)
        guard words.count > 1 else { return [] }
        // NEAR counts what stands between the first and the last word, the ones asked for included.
        let near = "NEAR(\(words.map(quoted).joined(separator: " "))*, \(words.count - 2 + 10))"
        return [quoted(words.joined(separator: " ")) + "*", near]
    }

    private static func match(phrases: [String]) -> String? {
        phrases.isEmpty ? nil : phrases.map { "(title : \(quoted($0)) OR body : \(quoted($0)))" }.joined(separator: " AND ")
    }

    private static func joined(_ parts: [String?], _ operation: String) -> String? {
        let parts = parts.compactMap { $0 }
        return parts.count < 2 ? parts.first : parts.map { "(\($0))" }.joined(separator: " \(operation) ")
    }

    /// Thai, Japanese, Chinese, Korean and their neighbours write no spaces
    /// between words, so a title is searched anywhere in it.
    static func isUnsegmented(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF, 0x3005...0x3007, 0x3040...0x30FF, 0x3130...0x318F,
             0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x2FA1F: true
        default: false
        }
    }
}

/// What a search row says under its title.
enum SearchSnippet {
    /// The words around a match in the body, as a reader sees them: the
    /// note's title (already the row's title) and its filing (`Type: #person`,
    /// tags, bare links) left out. The index keeps a note's words on one line,
    /// so filing goes word by word: a tag or link, with the `Label:` and list
    /// marker before it. Nil when no match is left, a hit in the title or a
    /// tag alone: the row then keeps its preview, the note's first real
    /// sentence. Matches are marked with U+0001.
    static func bodyWords(_ snippet: String, title: String) -> String? {
        var text = Substring(snippet.trimmingCharacters(in: .whitespacesAndNewlines))
        // The body opens with the title's heading: step over its characters.
        if !title.isEmpty, let prefix = ["# " + title, title].first(where: { plain(text).hasPrefix($0) }) {
            var left = prefix.count
            while left > 0, let first = text.first {
                if first != mark { left -= 1 }
                text = text.dropFirst()
            }
        }
        var kept: [Substring] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard isFiling(plain(word)) else { kept.append(word); continue }
            if let label = kept.last, plain(label).hasSuffix(":") { kept.removeLast() }
            while let marker = kept.last, ["-", "*", "+"].contains(plain(marker)) { kept.removeLast() }
        }
        let words = kept.joined(separator: " ")
        guard words.contains(mark) else { return nil }
        return plain(Substring(words))
    }

    /// A snippet cut to open on its match, which a row one line long would
    /// otherwise push off its end. One that opens the note stays whole, for
    /// `bodyWords` to step over the title.
    static func fromMatch(_ snippet: String) -> String {
        guard snippet.hasPrefix("…"), let start = snippet.firstIndex(of: mark) else { return snippet }
        return "…" + snippet[start...]
    }

    private static let mark: Character = "\u{1}"
    private static func plain(_ text: Substring) -> String { String(text.filter { $0 != mark }) }

    /// A tag or a bare link, maybe followed by a comma.
    private static func isFiling(_ word: String) -> Bool {
        let word = word.hasSuffix(",") ? String(word.dropLast()) : word
        return (word.hasPrefix("#") && word.count > 1) || word.hasPrefix("http://") || word.hasPrefix("https://") || word.hasPrefix("<http")
    }
}
