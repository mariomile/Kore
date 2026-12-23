import Foundation

/// A note whose prose names another note's title without linking to it
/// (core indexing/unlinked-mentions.ts): Obsidian's "unlinked references".
struct UnlinkedMention: Identifiable, Hashable, Sendable {
    let note: NoteSummary
    /// The mentioned note's title: the spelling the link conversion writes.
    let targetTitle: String
    /// The occurrence's line, trimmed around it when it runs long.
    let snippet: String
    /// The matched words inside `snippet`, in UTF-16 offsets.
    let match: Range<Int>
    var id: String { note.id }
}

/// The rules both halves share: what the panel shows is exactly what the
/// Link click edits. Occurrences are found by `ReplaceScan` (whole word, any
/// case), so frontmatter, code, wiki and Markdown links and the source's own
/// `# ` title are never rewritten.
enum UnlinkedMentions {
    /// Titles shorter than this match half the vault ("AI"): no mentions.
    static let minimumTitle = 3
    /// The panel is a nudge, not a report.
    static let limit = 20
    /// Context kept on each side of the match when a line runs long.
    private static let context = 100

    /// Markdown links and images, label and address both (core's
    /// MARKDOWN_LINK_RE): linking the label would write `[[[Title]]](url)`,
    /// and the label is already a link. Replace in vault rewrites labels, so
    /// `ReplaceScan` leaves them in. Comments too: an embed's snapshot is one.
    private static let markdownLink = try! NSRegularExpression(pattern: #"!?\[[^\]\n]*\]\([^)\n]*\)|<!--.*?-->"#)

    /// The first linkable occurrence of `title` in `text`, as UTF-16 offsets.
    static func occurrence(of title: String, in text: String) -> Range<Int>? {
        let links = markdownLink.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
        return ReplaceScan.matches(in: text, .init(needle: title, matchCase: false, wholeWord: true))
            .first { match in match.skipped == nil && !links.contains { $0.location < match.to && NSMaxRange($0) > match.from } }
            .map { $0.from..<$0.to }
    }

    /// `text` with its first unlinked mention of `title` made a wiki link,
    /// nil when none is left (the note changed, or someone linked it first).
    /// A match that differs by case keeps its spelling as the alias, so the
    /// prose reads exactly as written: `[[Title|title]]`.
    static func linking(_ title: String, in text: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // A title with link syntax would write a link that never parses back.
        guard !title.isEmpty, title.rangeOfCharacter(from: CharacterSet(charactersIn: "[]|")) == nil,
              let found = occurrence(of: title, in: text) else { return nil }
        let raw = text as NSString
        let range = NSRange(location: found.lowerBound, length: found.count)
        let matched = raw.substring(with: range)
        let link = matched == title ? "[[\(title)]]" : "[[\(title)|\(matched)]]"
        return raw.replacingCharacters(in: range, with: link)
    }

    /// The occurrence's line as a reader sees it, with an ellipsis where it was cut.
    static func snippet(around found: Range<Int>, in text: String) -> (text: String, match: Range<Int>) {
        let raw = text as NSString
        let line = raw.lineRange(for: NSRange(location: found.lowerBound, length: 0))
        func reading(_ from: Int, _ to: Int) -> NSString { InlineEmbeds.reading(raw.substring(with: NSRange(location: from, length: to - from))) as NSString }
        let before = reading(line.location, found.lowerBound), after = reading(found.upperBound, NSMaxRange(line))
        let head = before.length > context ? "…" + before.substring(from: before.length - context) : String((before as String).drop(while: \.isWhitespace))
        let tail = after.length > context ? after.substring(to: context) + "…" : (after as String).replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        let start = (head as NSString).length
        return (head + raw.substring(with: NSRange(location: found.lowerBound, length: found.count)) + tail, start..<(start + found.count))
    }
}

extension Vault {
    /// Notes that name `path`'s title without linking to it, newest first.
    /// One FTS phrase query recalls them; each is confirmed on its file, so a
    /// tokenizer near-miss never shows. Daily notes (date titles), short
    /// titles, sources already linking here and private notes give none: a
    /// private note's words must never surface in another note's footer.
    /// Waits for the index, so off the main thread.
    func unlinkedMentions(to path: String) -> [UnlinkedMention] {
        guard let index,
              let target = index.rows("SELECT title, daily_date FROM notes WHERE path = ?", [.path(path)], { (title: $0.text(0), daily: $0.optional(1)) }).first,
              target.daily == nil else { return [] }
        let title = target.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count >= UnlinkedMentions.minimumTitle else { return [] }
        let phrase = "body : \"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        let candidates = index.rows("""
            SELECT \(NoteSummary.columns) FROM search_fts f JOIN notes n ON n.id = f.rowid
            WHERE search_fts MATCH ? AND n.path != ? AND n.is_private = 0 AND n.kind != 'template'
              AND NOT EXISTS (SELECT 1 FROM backlinks b WHERE b.target_path = ? AND b.source_path = n.path)
            ORDER BY coalesce(strftime('%s', n.daily_date) * 1000, n.mtime) DESC, n.path
            LIMIT ?
            """, [.text(phrase), .path(path), .path(path), .int(Int64(UnlinkedMentions.limit * 2))]) { NoteSummary($0) }
        var found: [UnlinkedMention] = []
        for note in candidates {
            guard let text = try? read(note.path), let hit = UnlinkedMentions.occurrence(of: title, in: text) else { continue }
            let line = UnlinkedMentions.snippet(around: hit, in: text)
            found.append(UnlinkedMention(note: note, targetTitle: title, snippet: line.text, match: line.match))
            if found.count == UnlinkedMentions.limit { break }
        }
        return found
    }

    /// Makes the mention in `sourcePath` a `[[link]]`, on a fresh read: false
    /// when no unlinked occurrence is left to convert.
    func linkMention(_ mention: UnlinkedMention) throws -> Bool {
        let text = try read(mention.note.path)
        guard let next = UnlinkedMentions.linking(mention.targetTitle, in: text) else { return false }
        _ = try save(next, to: mention.note.path, base: text)
        return true
    }
}
