import Foundation

/// One line of a note as the foot of another page quotes it: a line that
/// links to that page (incoming backlinks), one that names it (unlinked
/// mentions), a day's words (On this day). It reads as its note shows it,
/// without its Markdown, the words about that page apart from the rest.
struct SourceQuote: Hashable, Sendable {
    enum Piece: Hashable, Sendable {
        case words(String)
        /// The link to the page, or its name.
        case here(String)
    }

    /// Where the line opens in its note, in UTF-16 units; nil for a property,
    /// which a page draws as a field.
    var offset: Int?
    /// Whether the line's task is closed; nil for a line that is no task.
    var isDone: Bool?
    var pieces: [Piece]

    var text: String {
        pieces.map { piece in
            switch piece {
            case let .words(words), let .here(words): words
            }
        }.joined()
    }

    /// Plain words, about no page in particular.
    static func words(_ words: String) -> SourceQuote { SourceQuote(pieces: [.words(words)]) }
}

/// The lines of one source, read once for every quote taken from it.
struct QuotedSource {
    private let text: NSString
    /// Where the note's words start, past its properties.
    private let body: Int

    init(_ text: String) {
        self.text = text as NSString
        body = NoteFrontmatter.split(text).map { text[..<$0.body].utf16.count } ?? 0
    }

    /// The lines that hold the links starting at `offsets`, in the note's
    /// order, each once however many of the links it holds. An offset where no
    /// link stands gives none: the note changed since it was indexed.
    func quotes(ofLinksAt offsets: [Int]) -> [SourceQuote] {
        let links = Set(offsets).sorted().compactMap(link(at:))
        return Dictionary(grouping: links) { line(at: $0.range.location).location }
            .sorted { $0.key < $1.key }
            .map { quote($0.value) }
    }

    /// The line around `words` of the note, shown apart as they are written.
    func quote(ofWordsAt words: Range<Int>) -> SourceQuote {
        let range = NSRange(location: words.lowerBound, length: words.count)
        return quote([Mark(range: range, label: text.substring(with: range))])
    }

    // MARK: Lines

    /// A place in the note and the words it reads as.
    private struct Mark {
        let range: NSRange
        let label: String
    }

    private func line(at offset: Int) -> NSRange { text.lineRange(for: NSRange(location: offset, length: 0)) }

    private func link(at offset: Int) -> Mark? {
        guard offset >= 0, offset < text.length else { return nil }
        let rest = NSRange(location: offset, length: NSMaxRange(line(at: offset)) - offset)
        guard let match = LineReading.link.firstMatch(in: text as String, options: .anchored, range: rest) else { return nil }
        var range = match.range
        // An embedded note: its `!` goes with it.
        if offset > 0, text.character(at: offset - 1) == 0x21 { range = NSRange(location: offset - 1, length: range.length + 1) }
        return Mark(range: range, label: LineReading.label(of: match, in: text))
    }

    private func quote(_ marks: [Mark]) -> SourceQuote {
        let first = marks[0].range.location, line = line(at: first), isProperty = first < body
        var isDone: Bool?
        var pieces: [SourceQuote.Piece] = []
        var at = line.location
        func words(upTo end: Int) {
            let raw = text.substring(with: NSRange(location: at, length: end - at))
            var words = raw
            if at == line.location {
                (words, isDone) = LineReading.unmarked(raw)
                if isProperty { words = LineReading.property(raw, above: { key(above: line.location) }) }
            }
            words = isProperty ? LineReading.unquoted(words) : LineReading.plain(words)
            if !words.isEmpty { pieces.append(.words(words)) }
        }
        for mark in marks {
            words(upTo: mark.range.location)
            pieces.append(.here(mark.label))
            at = NSMaxRange(mark.range)
        }
        words(upTo: NSMaxRange(line))
        return SourceQuote(offset: isProperty ? nil : line.location, isDone: isDone, pieces: LineReading.fitted(pieces))
    }

    /// The property a `- item` line belongs to: the nearest key over it.
    private func key(above offset: Int) -> String? {
        var at = offset
        while at > 0 {
            let above = line(at: at - 1)
            let words = text.substring(with: above)
            if let first = words.first, !first.isWhitespace, first != "-" { return words.split(separator: ":").first.map(String.init) }
            at = above.location
        }
        return nil
    }
}

/// How a line's Markdown reads as words.
private enum LineReading {
    /// `[[target|alias]]`, then `[label](address)`.
    static let link = expression(#"\[\[([^\]\n]+)\]\]|\[([^\]\n]*)\]\([^)\n]*\)"#)
    /// What stands before the words: quote and callout, heading, list and
    /// task box, a task's priority.
    private static let marker = expression(
        #"^\s*(?:(?:>\s*)+(?:\[![\w-]+\][+-]?\s*)?)?(?:(?:[-*+]|\d+[.)])\s+(?:(\#(TaskMarks.box))\s+(?:!{1,2}\s+)?)?)?(?:#{1,6}\s+)?"#)
    private static let token = expression([
        #"!?"# + link.pattern,
        #"@repeat\(\s*[^()\s]+\s*\)"#,
        #"(?<![\w@])@(?=\d{1,2}:\d{2}(?!\d))"#,
        #"(?:^|(?<=\s))\^[A-Za-z0-9-]+\s*$"#,
        #"\s*(?<!\\)\|\s*"#,
        #"\*\*|__|~~|`|==|(?<![\w*\\])\*(?!\s)|(?<![\s\\])\*(?![\w*])"#,
        #"\\(?=[\\`*_\[\]#|~])"#,
    ].joined(separator: "|"))

    private static func expression(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    /// The line after what stands before its words, and whether its task is closed.
    static func unmarked(_ line: String) -> (words: String, isDone: Bool?) {
        let text = line as NSString
        guard let match = marker.firstMatch(in: line, range: NSRange(location: 0, length: text.length)) else { return (line, nil) }
        let box = match.range(at: 1)
        return (text.substring(from: NSMaxRange(match.range)),
                box.location == NSNotFound ? nil : TaskMarks.closed(in: text.substring(with: box)))
    }

    static func plain(_ markdown: String) -> String {
        replacing(token, in: InlineEmbeds.reading(markdown)) { match, text in
            let whole = text.substring(with: match.range)
            if whole.hasPrefix("!") { return "" }
            if whole.hasPrefix("[") { return label(of: match, in: text) }
            if whole.hasPrefix("@"), let rule = TaskRepeats.parse(whole) { return TaskRepeats.label(rule).lowercased() }
            // A table's cells.
            if whole.contains("|") { return " · " }
            return ""
        }
    }

    /// What a link shows: its own words, else the note's name, a day as a date.
    static func label(of match: NSTextCheckingResult, in text: NSString) -> String {
        guard match.range(at: 1).location != NSNotFound else { return text.substring(with: match.range(at: 2)) }
        let inner = text.substring(with: match.range(at: 1)).replacingOccurrences(of: "\\|", with: "|")
        let parts = inner.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, !parts[1].isEmpty { return parts[1] }
        let target = parts.first ?? inner, name = target.prefix { $0 != "#" }
        guard !name.isEmpty else { return String(target.drop { $0 == "#" || $0 == "^" }) }
        let file = name.split(separator: "/").last.map(String.init) ?? String(name)
        let title = file.hasSuffix(".md") ? String(file.dropLast(3)) : file
        return NoteSummary.day(titled: title).map { DatePrefs.shortDate($0) } ?? title
    }

    // MARK: Properties

    /// `lead: ` as written; a list's item after the name of its list.
    static func property(_ line: String, above key: () -> String?) -> String {
        guard let dash = line.range(of: #"^\s*-\s+"#, options: .regularExpression) else { return line }
        let item = String(line[dash.upperBound...])
        return key().map { "\($0): \(item)" } ?? item
    }

    /// A property's value without the marks YAML needs.
    static func unquoted(_ yaml: String) -> String {
        replacing(link, in: yaml) { match, text in label(of: match, in: text) }
            .replacingOccurrences(of: #"["'\[\]]"#, with: "", options: .regularExpression)
    }

    // MARK: Length

    #if KORE_MAC
    /// The most characters before the page's own name, which then shows in
    /// the three lines a quote has.
    private static let lead = 160
    #else
    private static let lead = 64
    #endif
    /// More than three lines hold.
    private static let limit = 480

    /// The pieces without the blanks at their ends, starting near enough to
    /// the page's name for a quote's three lines to show it.
    static func fitted(_ pieces: [SourceQuote.Piece]) -> [SourceQuote.Piece] {
        var pieces = pieces
        if case let .words(words)? = pieces.first {
            var words = trimmed(words, at: .leading)
            if words.count > lead, pieces.count > 1 {
                let near = words.suffix(lead)
                words = "…" + (near.firstIndex(of: " ").map { near[near.index(after: $0)...] } ?? near)
            }
            pieces[0] = .words(words)
        }
        if case let .words(words)? = pieces.last {
            var words = trimmed(words, at: .trailing)
            if words.count > limit {
                let near = words.prefix(limit)
                words = near[..<(near.lastIndex(of: " ") ?? near.endIndex)] + "…"
            }
            pieces[pieces.count - 1] = .words(words)
        }
        return pieces.filter { $0 != .words("") }
    }

    private enum End { case leading, trailing }
    private static func trimmed(_ words: String, at end: End) -> String {
        words.replacingOccurrences(of: end == .leading ? #"^[\s·]+"# : #"[\s·]+$"#, with: "", options: .regularExpression)
    }

    private static func replacing(_ pattern: NSRegularExpression, in words: String, _ made: (NSTextCheckingResult, NSString) -> String) -> String {
        let text = words as NSString
        var out = "", at = 0
        for match in pattern.matches(in: words, range: NSRange(location: 0, length: text.length)) {
            out += text.substring(with: NSRange(location: at, length: match.range.location - at)) + made(match, text)
            at = NSMaxRange(match.range)
        }
        return out + text.substring(from: at)
    }
}
