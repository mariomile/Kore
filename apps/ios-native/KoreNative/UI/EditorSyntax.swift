import Foundation

/// The Markdown shapes the editor draws as more than styled text, read from
/// the raw note (the file itself never changes). Foundation only, so the
/// rules can be checked outside the app.
enum EditorSyntax {
    // MARK: Picture embeds

    // MARK: Web links

    /// A web address written bare in the text (not inside `[..](..)` or `<..>`),
    /// without the sentence's closing punctuation or a mark that closes around it.
    static let bareURL = try! NSRegularExpression(pattern: #"(?<![(<\[\w])https?://(?:[^\s<>()\[\]]|\([^\s<>()\[\]]*\))*(?:[^\s<>()\[\].,;:!?'"*_~]|\([^\s<>()\[\]]*\))"#)

    /// The page a paragraph draws as a card, as Tauri's link cards: the
    /// paragraph is one http(s) URL, bare or as `[url](url)`.
    static func cardURL(_ line: String) -> String? {
        // Every styled line asks: most hold no address at all.
        guard line.contains("://") else { return nil }
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil { return text }
        let ns = text as NSString
        guard let m = namedCardURL.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              ns.substring(with: m.range(at: 1)) == ns.substring(with: m.range(at: 2)) else { return nil }
        return ns.substring(with: m.range(at: 2))
    }
    private static let namedCardURL = try! NSRegularExpression(pattern: #"^\[(https?://[^\]\s]+)\]\((https?://[^)\s]+)\)$"#, options: .caseInsensitive)

    // MARK: Emphasis

    /// `**words**` or `__words__`; the first may hold `*more marks*`. Marks
    /// sit against their words (`** a **` is not bold) and an escaped `\*` is
    /// no mark. The body is atomic, so a line of unclosed stars costs one pass.
    static let bold = try! NSRegularExpression(pattern: #"""
        (?<!\\)\*\*
        (?: \*[^\s*][^*\n]*\*(?!\*) | (?=[^\s*]) )     # opens on an italic pair, or on a word
        (?> (?: [^*\n]
              | (?<![\p{L}\p{N}\\*])\*[^\s*][^*\n]*\*(?:(?!\*)|(?=\*\*))     # an italic pair
              | (?<!\*)\*(?!\*)                                     # a star of its own (`2 * 3`)
            )* )
        (?<=[^\s\\])\*\*
        |
        (?<![\w\\])__(?=[^\s_])
        (?> (?: [^_\n] | _(?!_) )* )
        (?<=[^\s\\])__(?!\w)
        """#, options: .allowCommentsAndWhitespace)

    /// `*words*`, which may hold `**bold**`. Right after or before a `**`
    /// too (`**a***b*`, `**a *b***`), never inside a word (`2*3*4`); `_` is a
    /// mark here, not a letter (`_a *b*_`).
    static let italic = try! NSRegularExpression(pattern: #"""
        (?: (?<![*\p{L}\p{N}\\]) | (?<=[^*]\*\*) | (?<=^\*\*) )
        \*(?!\s|\*(?!\*[^*\s]))
        (?: [^*\n] | \*\*[^*\n]+\*\* )+
        (?<![\s\\])\*(?: (?![*\p{L}\p{N}]) | (?=\*\*(?!\*)) )
        """#, options: .allowCommentsAndWhitespace)

    /// `_words_`, which may hold `*words*` and `snake_case`: a pattern of its
    /// own, so each may sit inside the other.
    static let underscored = try! NSRegularExpression(pattern: #"""
        (?<![\w\\_])_(?![\s_])
        (?: [^_\n] | (?<=\w)_(?=\w) )+
        (?<![\s\\])_(?![\w_])
        """#, options: .allowCommentsAndWhitespace)

    // MARK: Dividers

    /// `---`, `* * *`, `___`: three or more of one mark, spaces between.
    /// Called on every line, so a line of words is turned down at its first
    /// character without copying it.
    static func isRule(_ raw: String) -> Bool {
        var mark: UInt8 = 0
        var count = 0
        for byte in raw.utf8 {
            if byte == 0x20 { continue }
            if mark == 0 {
                guard byte == UInt8(ascii: "-") || byte == UInt8(ascii: "*") || byte == UInt8(ascii: "_") else { return false }
                mark = byte
            } else if byte != mark {
                return false
            }
            count += 1
        }
        return count >= 3
    }

    // MARK: Date chips

    /// What a `[[YYYY-MM-DD]]` chip in the editor reads, as Tauri's
    /// `formatDateChip`: `Mon, Nov 16`, the year in place of the weekday away
    /// from this year. Nil when the target is not a date.
    static func dateChipLabel(_ target: String, today: Date = Date()) -> String? {
        guard let day = day(target) else { return nil }
        let calendar = Calendar.current
        let thisYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
        return dayFormat(thisYear ? "EEE, MMM d" : "MMM d, yyyy").string(from: day)
    }

    /// What a due date reads in the lists (task rows, card previews): Today,
    /// Tomorrow, Yesterday, the weekday for the days ahead this week, else
    /// the editor chip's absolute date. Nil when the target is not a date.
    static func relativeDateLabel(_ target: String, today: Date = Date()) -> String? {
        guard let day = day(target) else { return nil }
        let calendar = Calendar.current
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: day)).day ?? 0 {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return dayFormat("EEEE").string(from: day)
        default: return dateChipLabel(target, today: today)
        }
    }

    private static func day(_ target: String) -> Date? {
        guard target.utf16.count == 10 else { return nil }
        // By hand: a note full of tasks reads dozens of these on every
        // restyle, and a formatter takes 1 ms for each.
        let parts = target.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: numbers[0], month: numbers[1], day: numbers[2])
        return date.isValidDate ? date.date : nil
    }

    /// One formatter per pattern: chips are drawn on every restyle.
    private static var formatters: [String: DateFormatter] = [:]
    private static func dayFormat(_ pattern: String) -> DateFormatter {
        if let f = formatters[pattern] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        f.isLenient = false
        formatters[pattern] = f
        return f
    }

    // MARK: Callouts

    /// Obsidian's callout kinds, in the slash menu's order (core's CALLOUT_KINDS).
    static let calloutKinds = ["note", "abstract", "info", "todo", "tip", "success", "question", "warning", "failure", "danger", "bug", "example", "quote"]
    static let calloutAliases = [
        "summary": "abstract", "tldr": "abstract", "hint": "tip", "important": "tip", "check": "success", "done": "success",
        "help": "question", "faq": "question", "caution": "warning", "attention": "warning", "fail": "failure",
        "missing": "failure", "error": "danger", "cite": "quote",
    ]
    /// `> [!kind]- Title`: the kind, the fold sign, the title.
    static let calloutHead = try! NSRegularExpression(pattern: #"^[ \t]*>[ \t]?\[!([A-Za-z-]+)\]([+-]?)[ \t]*(.*)$"#)

    /// Whether `text`'s first line opens a callout.
    static func isCalloutHead(_ text: String) -> Bool {
        let line = String(text.prefix { !$0.isNewline })
        return calloutHead.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// A written kind as Obsidian reads it: aliases fold in, an unknown kind is a note.
    static func calloutKind(_ raw: String) -> String {
        let kind = raw.lowercased()
        return calloutKinds.contains(kind) ? kind : calloutAliases[kind] ?? "note"
    }

    /// The callout holding `line`: its run of `>` lines whose first one
    /// names a kind, and where `line` sits in it.
    static func callout(_ text: NSString, _ line: NSRange) -> (block: NSRange, kind: String, first: Bool, last: Bool)? {
        guard let run = run(text, line, where: isQuoted) else { return nil }
        let head = text.substring(with: run.first)
        guard let m = calloutHead.firstMatch(in: head, range: NSRange(location: 0, length: (head as NSString).length)) else { return nil }
        let kind = calloutKind((head as NSString).substring(with: m.range(at: 1)))
        return (NSRange(location: run.first.location, length: NSMaxRange(run.last) - run.first.location), kind, line.location == run.first.location, line.location >= run.last.location)
    }

    /// The run of `>` lines holding `line`, a callout or not.
    static func quote(_ text: NSString, _ line: NSRange) -> NSRange? {
        run(text, line, where: isQuoted).map { NSUnionRange($0.first, $0.last) }
    }

    private static func isQuoted(_ line: String) -> Bool { line.drop { $0 == " " || $0 == "\t" }.first == ">" }

    // MARK: Tables

    private static let tableSeparator = try! NSRegularExpression(pattern: #"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#)

    /// The GFM table holding `line`: a run of `|` rows whose second row is
    /// the `|---|` separator, and which row `line` is.
    static func table(_ text: NSString, _ line: NSRange) -> (block: NSRange, rows: [NSRange], row: Int)? {
        guard let run = run(text, line, where: isPipeRow) else { return nil }
        var rows: [NSRange] = [], cursor = run.first.location
        while cursor <= run.last.location {
            let r = text.lineRange(for: NSRange(location: cursor, length: 0))
            rows.append(r)
            cursor = NSMaxRange(r)
        }
        guard rows.count >= 2, isSeparator(rows[1], in: text), let row = rows.firstIndex(where: { $0.location == line.location }) else { return nil }
        return (NSRange(location: run.first.location, length: NSMaxRange(run.last) - run.first.location), rows, row)
    }

    /// The runs of `|` rows that `lines` are in or next to, and whether each is
    /// a table: an edit there can make one of them, end one or move its columns.
    static func pipeRows(touching lines: NSRange, in text: NSString) -> [(range: NSRange, isTable: Bool)] {
        var found: [(range: NSRange, isTable: Bool)] = []
        for at in [lines.location, max(lines.location, NSMaxRange(lines) - 1)] where !found.contains(where: { NSLocationInRange(at, $0.range) }) {
            guard let run = run(text, NSRange(location: at, length: 0), where: isPipeRow) else { continue }
            let second = NSMaxRange(run.first)
            found.append((NSRange(location: run.first.location, length: NSMaxRange(run.last) - run.first.location),
                          second < NSMaxRange(run.last) && isSeparator(text.lineRange(for: NSRange(location: second, length: 0)), in: text)))
        }
        return found
    }

    private static func isPipeRow(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("|") }

    private static func isSeparator(_ line: NSRange, in text: NSString) -> Bool {
        let row = text.substring(with: line).trimmingCharacters(in: .newlines)
        return tableSeparator.firstMatch(in: row, range: NSRange(location: 0, length: (row as NSString).length)) != nil
    }

    private static let lookBehind = 400

    /// Local to one forward styling pass. Reuse the column and cell widths
    /// until we leave the table. The next edit or resize starts a fresh pass.
    struct TableLayout {
        private var rows: [NSRange] = []
        private var measurements: [[CGFloat]] = []
        private(set) var row = 0
        private(set) var widths: [CGFloat] = []
        private(set) var edges: [CGFloat] = []
        var last: Bool { row == rows.count - 1 }
        var cellWidths: [CGFloat] { measurements[row] }

        mutating func advance(_ text: NSString, _ line: NSRange, active: Bool, width: CGFloat,
                              pad: CGFloat, measure: (String, Bool) -> CGFloat) -> Bool {
            if row + 1 < rows.count, row < EditorSyntax.lookBehind, rows[row + 1].location == line.location {
                row += 1
            } else {
                guard let table = EditorSyntax.table(text, line) else { return false }
                self = TableLayout()
                rows = table.rows
                row = table.row
            }
            // A caret-only restyle needs no grid. The first displayed row
            // measures even the active row, since it can be the widest.
            guard !active, row != 1, measurements.isEmpty else { return true }
            for (index, range) in rows.enumerated() {
                if index == 1 { measurements.append([]); continue }
                let raw = text.substring(with: range).trimmingCharacters(in: .newlines)
                let ns = raw as NSString
                let cells = EditorSyntax.tableCells(raw).cells.map { measure(ns.substring(with: $0), index == 0) }
                measurements.append(cells)
                for (column, size) in cells.enumerated() {
                    if column < widths.count { widths[column] = max(widths[column], size) } else { widths.append(size) }
                }
            }
            let natural = widths.reduce(0, +)
            let room = width - 2 * pad * CGFloat(widths.count)
            guard natural > 0, natural <= room else { return true }
            widths = widths.map { $0 + (room - natural) * $0 / natural }
            edges = [0]
            for size in widths { edges.append(edges[edges.count - 1] + size + 2 * pad) }
            return true
        }
    }

    /// A table row's cells, between its pipes (an escaped `\|` stays in
    /// its cell), from the start of the row; the pipes' offsets too.
    static func tableCells(_ row: String) -> (cells: [NSRange], pipes: [Int]) {
        let ns = row as NSString
        var pipes: [Int] = []
        var i = 0
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 92 { i += 2; continue } // backslash escapes the next character
            if c == 124 { pipes.append(i) }
            i += 1
        }
        var cells: [NSRange] = []
        for (a, b) in zip(pipes, pipes.dropFirst()) { cells.append(NSRange(location: a + 1, length: b - a - 1)) }
        // A row may leave off its closing pipe.
        if let last = pipes.last {
            let tail = ns.substring(from: last + 1).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { cells.append(NSRange(location: last + 1, length: ns.length - last - 1)) }
        }
        return (cells, pipes)
    }

    /// The lines around `line` (it included) that `isPart` accepts.
    private static func run(_ text: NSString, _ line: NSRange, where isPart: (String) -> Bool) -> (first: NSRange, last: NSRange)? {
        guard text.length > 0 else { return nil }
        let own = text.lineRange(for: NSRange(location: min(line.location, text.length - 1), length: 0))
        guard isPart(text.substring(with: own)) else { return nil }
        var first = own, last = own, steps = 0
        while first.location > 0, steps < lookBehind {
            let previous = text.lineRange(for: NSRange(location: first.location - 1, length: 0))
            guard isPart(text.substring(with: previous)) else { break }
            first = previous
            steps += 1
        }
        while NSMaxRange(last) < text.length, steps < 800 {
            let next = text.lineRange(for: NSRange(location: NSMaxRange(last), length: 0))
            guard isPart(text.substring(with: next)) else { break }
            last = next
            steps += 1
        }
        return (first, last)
    }

    // MARK: X post cards

    /// The byline of a post saved from X (`placed-capture.ts`): a bullet, never
    /// a task, at any depth, linking the post's status page (its address is group 1).
    static let xByline = try! NSRegularExpression(pattern: #"^[ \t]*[-*+] (?!\#(TaskMarks.box) ).*\]\((https?://(?:www\.|mobile\.)?(?:x|twitter)\.com/\w+/status(?:es)?/\d+)"#)

    /// One line's place in an X post's card: the whole list item, the post
    /// itself (`post`: the byline down to its last quoted line, without that
    /// line's newline; the person's own words under it stay out), and whether
    /// the line is the card's first or last.
    typealias XCard = (item: NSRange, post: NSRange, first: Bool, last: Bool)

    /// A byline's parts, read from the line Kore writes (placed-capture.ts):
    /// `- ![|40](assets/x-avatar-me.jpg) **Name** [@me](…) [8 Dec 2026](…) [[X posts]]`.
    struct XBylineParts { let avatar: String?; let name: String; let handle: String; let date: String?; let pill: String?
        /// The post's own page on X (the date's link).
        var post: String? = nil }
    private static let xStatus = try! NSRegularExpression(pattern: #"https?://(?:www\.|mobile\.)?(?:x|twitter)\.com/\w+/status(?:es)?/\d+"#)
    private static let xBylinePattern = try! NSRegularExpression(pattern:
        #"^\s*(?:[-*+]\s+)?(?:!\[[^\]]*\]\((?:<([^>]+)>|([^)\s]+))\)\s*)?\*\*(.+?)\*\*\s*\[(@[^\]]+)\]\([^)]*\)\s*(?:\[([^\]]+)\]\([^)]*\))?\s*(?:\[\[([^\]|]+)(?:\|([^\]]+))?\]\])?"#)

    static func xBylineParts(_ line: String) -> XBylineParts? {
        let ns = line as NSString
        guard let m = xBylinePattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        // A path with spaces is written in angle brackets, as Markdown allows.
        return XBylineParts(avatar: group(1) ?? group(2), name: group(3) ?? "", handle: group(4) ?? "",
                            date: group(5), pill: group(7) ?? group(6),
                            post: xStatus.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) })
    }

    static func isXByline(_ line: String) -> Bool {
        xByline.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// The X post item holding `line`, as Tauri's link-cards.css finds it: a
    /// byline item, at any depth, with a quoted post right under it. Its lines
    /// (blank ones between them too) draw as one soft card.
    /// With `walks`, a styling pass looks for each post's ends once.
    static func xCard(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> XCard? {
        guard text.length > 0 else { return nil }
        if let met = walks?.post, NSLocationInRange(line.location, met.item) { return cardPart(of: met, line) }
        // Up from item to item, each less indented than what it holds, to the
        // top one: the outermost post wins.
        var head = text.lineRange(for: NSRange(location: min(line.location, text.length - 1), length: 0))
        var least = Int.max, bylines: [NSRange] = []
        while true {
            if let inset = inset(text, head), inset < least {
                least = inset
                if isXByline(text.substring(with: head)) { bylines.append(head) }
            }
            guard least > 0, head.location > 0 else { break }
            let above = text.lineRange(for: NSRange(location: head.location - 1, length: 0))
            // Up into lines already looked at: what holds them is no post, and
            // a post there ends above this line.
            if [walks?.post?.item, walks?.noPost].contains(where: { $0.map { NSLocationInRange(above.location, $0) } ?? false }) { break }
            head = above
        }
        // A post that ends above `line` keeps its own lines out of `noPost`.
        var clear = head.location
        for byline in bylines.reversed() {
            guard let found = xPost(text, byline) else { continue }
            guard line.location < NSMaxRange(found.item) else { clear = max(clear, NSMaxRange(found.item)); continue }
            walks?.post = found
            return cardPart(of: found, line)
        }
        walks?.noPost = NSRange(location: clear, length: max(0, NSMaxRange(line) - clear))
        return nil
    }

    private static func cardPart(of found: (item: NSRange, post: NSRange), _ line: NSRange) -> XCard {
        (found.item, found.post, line.location == found.item.location, NSMaxRange(line) >= NSMaxRange(found.item))
    }

    /// The item under `byline`, down to its last line, and the post in it, down
    /// to the end of its quote; nil with no quote right under it (one inside an
    /// item it holds is that item's).
    private static func xPost(_ text: NSString, _ byline: NSRange) -> (item: NSRange, post: NSRange)? {
        guard let own = inset(text, byline) else { return nil }
        var end = NSMaxRange(byline), cursor = end, children: Int?
        // The quote's end, and whether its lines still follow one another.
        var quoted: Int?, inQuote = false
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            cursor = NSMaxRange(next)
            guard let inset = inset(text, next) else { inQuote = false; continue }
            guard inset > own else { break }
            let direct = children ?? inset
            children = direct
            end = cursor
            let isQuote = inset <= direct && firstMark(text, next) == 62 // >
            inQuote = isQuote && (quoted == nil || inQuote)
            if inQuote { quoted = text.character(at: cursor - 1) == 10 ? cursor - 1 : cursor }
        }
        return quoted.map { (NSRange(location: byline.location, length: end - byline.location), NSRange(location: byline.location, length: $0 - byline.location)) }
    }

    /// The first character of `line` that is no indent.
    private static func firstMark(_ text: NSString, _ line: NSRange) -> unichar? {
        (line.location..<NSMaxRange(line)).lazy.map { text.character(at: $0) }.first { $0 != 32 && $0 != 9 }
    }

    /// How far in a line starts, a tab as two spaces; nil for a blank line.
    private static func inset(_ text: NSString, _ line: NSRange) -> Int? {
        var inset = 0
        for at in line.location..<NSMaxRange(line) {
            switch text.character(at: at) {
            case 32: inset += 1
            case 9: inset += 2
            case 10, 13: return nil
            default: return inset
            }
        }
        return nil
    }
}

/// One styling pass's lazy list walks, by paragraph start: the item each
/// paragraph's walk up reached (nil: none). Long runs of continuation lines
/// then cost one walk, not one per line of up to 30 paragraphs each.
final class LazyWalks {
    struct Item { let depth: Int; let steps: Int }
    var found: [Int: Item?] = [:]
    /// The X post last met, and the indented lines last found to be in none:
    /// each of a post's lines asks which post it is in, and a post can be
    /// hundreds of lines long.
    var post: (item: NSRange, post: NSRange)?
    var noPost: NSRange?
    /// Whether the words set in that start here are under a list item.
    var underItem: [Int: Bool] = [:]
}
