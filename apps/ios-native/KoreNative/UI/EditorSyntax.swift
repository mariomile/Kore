import Foundation

/// The Markdown shapes the editor draws as more than styled text, read from
/// the raw note (the file itself never changes). Foundation only, so the
/// rules can be checked outside the app.
enum EditorSyntax {
    // MARK: Picture embeds

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif"]

    /// The picture an embed names and the size Obsidian's syntax asks for:
    /// `![[photo.png|300]]`, `![alt|40](face.jpg)`, `![|40x30](<a b.png> "t")`.
    /// Nil for a note embed (`![[Note]]`).
    static func imageEmbed(_ embed: String) -> (source: String, width: CGFloat?, height: CGFloat?)? {
        var source: String, label: String
        if embed.hasPrefix("![[") {
            let parts = embed.dropFirst(3).dropLast(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            source = (parts.first?.split(separator: "#", maxSplits: 1).first).map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            label = parts.count > 1 ? String(parts[1]) : ""
            guard imageExtensions.contains((source as NSString).pathExtension.lowercased()) else { return nil }
        } else {
            guard let open = embed.range(of: "](") else { return nil }
            label = String(embed[embed.index(embed.startIndex, offsetBy: 2)..<open.lowerBound])
            source = String(embed[open.upperBound...].dropLast()).trimmingCharacters(in: .whitespaces)
            if source.hasPrefix("<"), let close = source.firstIndex(of: ">") {
                source = String(source[source.index(after: source.startIndex)..<close])
            } else if let space = source.firstIndex(of: " ") {
                source = String(source[..<space])
            }
        }
        guard !source.isEmpty else { return nil }
        // The size is the label's last `|` part: `40` or `40x30`.
        let size = label.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard size.range(of: #"^\d+(x\d+)?$"#, options: .regularExpression) != nil else { return (source, nil, nil) }
        let numbers = size.split(separator: "x").compactMap { Double($0) }.map { CGFloat($0) }
        return (source, numbers.first, numbers.count > 1 ? numbers[1] : nil)
    }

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
        let rows = pipedRows(text, line)
        guard rows.count >= 2, let row = rows.firstIndex(where: { $0.location == line.location }), isTable(text, rows) else { return nil }
        return (NSRange(location: rows[0].location, length: NSMaxRange(rows[rows.count - 1]) - rows[0].location), rows, row)
    }

    private static func isTable(_ text: NSString, _ rows: [NSRange]) -> Bool {
        guard rows.count >= 2 else { return false }
        let second = text.substring(with: rows[1]).trimmingCharacters(in: .newlines)
        return tableSeparator.firstMatch(in: second, range: NSRange(location: 0, length: (second as NSString).length)) != nil
    }

    private static func startsWithPipe(_ text: NSString, _ row: NSRange) -> Bool {
        var at = row.location
        while at < NSMaxRange(row), case let character = text.character(at: at), character == 32 || character == 9 { at += 1 }
        return at < NSMaxRange(row) && text.character(at: at) == 124
    }

    /// The whole run of lines around `line` that start with a pipe, however long.
    private static func pipedRows(_ text: NSString, _ line: NSRange) -> [NSRange] {
        guard text.length > 0 else { return [] }
        let own = text.lineRange(for: NSRange(location: min(line.location, text.length - 1), length: 0))
        guard startsWithPipe(text, own) else { return [] }
        var above: [NSRange] = [], below: [NSRange] = [own]
        while case let top = above.last ?? own, top.location > 0,
              case let previous = text.lineRange(for: NSRange(location: top.location - 1, length: 0)), startsWithPipe(text, previous) { above.append(previous) }
        while case let end = NSMaxRange(below[below.count - 1]), end < text.length,
              case let next = text.lineRange(for: NSRange(location: end, length: 0)), startsWithPipe(text, next) { below.append(next) }
        return above.reversed() + below
    }

    /// A table's rows and column widths, measured once for as long as the
    /// text, its size and the page's width stay as they are. An edit inside
    /// one row (`edit`) measures that row alone.
    struct TableLayout {
        private(set) var rows: [NSRange] = []
        private var measurements: [[CGFloat]] = []
        /// Each column's longest word, and the row it is in.
        private var longest: [(word: String, row: Int)] = []
        /// A run of `|` lines that is no table: not read again on each of them.
        private var refused = NSRange(location: 0, length: 0)
        private(set) var row = 0
        /// Each column's room for words, inside its padding.
        private(set) var widths: [CGFloat] = []
        /// Where the columns start and end; empty when they do not fit the page.
        private(set) var edges: [CGFloat] = []
        /// The padding at each side of a cell.
        private(set) var pad: CGFloat = 0
        /// The table is wider than the page: its words wrap inside their columns.
        private(set) var wraps = false
        var last: Bool { row == rows.count - 1 }
        var cellWidths: [CGFloat] { measurements[row] }

        /// The narrowest column still worth drawing: two letters or so.
        private static let narrowest: CGFloat = 24
        /// Columns of a table that wraps move by this much at a time, so that
        /// a typed letter seldom moves them.
        private static let step: CGFloat = 8

        /// What an edit did to the table: nothing it knows of, new words in
        /// one row, or new words that moved the columns of every row.
        enum Change { case elsewhere, words, columns }

        /// Takes in an edit that made the text `delta` longer and left it with
        /// the line `line`. `elsewhere` leaves the layout out of date.
        mutating func edit(_ text: NSString, _ line: NSRange, delta: Int, width: CGFloat,
                           pad: CGFloat, measure: (String, Bool) -> CGFloat) -> Change {
            guard !measurements.isEmpty, let changed = index(of: line), changed != 1, rows[changed].length + delta == line.length,
                  text.lineRange(for: NSRange(location: line.location, length: 0)) == line, EditorSyntax.startsWithPipe(text, line) else { return .elsewhere }
            row = changed
            rows[changed].length = line.length
            for index in rows.indices.dropFirst(changed + 1) { rows[index].location += delta }
            let old = (edges, wraps)
            if read(changed, in: text, measure) { setColumns(width: width, pad: pad, measure) } else { measureAll(text, width: width, pad: pad, measure) }
            return old == (edges, wraps) ? .words : .columns
        }

        /// Moves to the table row `line`; false when it is in no table.
        mutating func advance(_ text: NSString, _ line: NSRange, active: Bool, width: CGFloat,
                              pad: CGFloat, measure: (String, Bool) -> CGFloat) -> Bool {
            if row + 1 < rows.count, rows[row + 1].location == line.location {
                row += 1
            } else if let known = index(of: line) {
                row = known
            } else {
                guard !NSLocationInRange(line.location, refused) else { return false }
                let found = EditorSyntax.pipedRows(text, line)
                guard let own = found.firstIndex(where: { $0.location == line.location }) else { return false }
                guard EditorSyntax.isTable(text, found) else {
                    refused = NSRange(location: found[0].location, length: NSMaxRange(found[found.count - 1]) - found[0].location)
                    return false
                }
                self = TableLayout()
                rows = found
                row = own
            }
            // A caret-only restyle needs no grid. The first displayed row
            // measures even the active row, since it can be the widest.
            if !active, row != 1, measurements.isEmpty { measureAll(text, width: width, pad: pad, measure) }
            return true
        }

        private mutating func measureAll(_ text: NSString, width: CGFloat, pad: CGFloat, _ measure: (String, Bool) -> CGFloat) {
            measurements = Array(repeating: [], count: rows.count)
            longest = []
            for index in rows.indices where index != 1 { _ = read(index, in: text, measure) }
            setColumns(width: width, pad: pad, measure)
        }

        /// Measures one row's cells; false when a column lost its longest
        /// word with them, and only the other rows can say which is next.
        private mutating func read(_ index: Int, in text: NSString, _ measure: (String, Bool) -> CGFloat) -> Bool {
            let raw = text.substring(with: rows[index]).trimmingCharacters(in: .newlines)
            let cells = EditorSyntax.tableCells(raw).cells.map { (raw as NSString).substring(with: $0) }
            measurements[index] = cells.map { measure($0, index == 0) }
            for (column, cell) in cells.enumerated() {
                if column == longest.count { longest.append(("", index)) }
                let length = longest[column].word.utf16.count, isItsOwn = longest[column].row == index
                // A cell no longer than the longest word so far holds no longer one.
                guard isItsOwn || cell.utf16.count > length else { continue }
                let word = EditorSyntax.cellWords(cell).split(whereSeparator: \.isWhitespace).max { $0.utf16.count < $1.utf16.count } ?? ""
                if word.utf16.count > length { longest[column] = (String(word), index) }
                else if isItsOwn, word.utf16.count < length { return false }
                else if isItsOwn { longest[column].word = String(word) }
            }
            return !longest.dropFirst(cells.count).contains { $0.row == index }
        }

        private func index(of line: NSRange) -> Int? {
            guard let first = rows.first, let end = rows.last, line.location >= first.location, line.location <= end.location else { return nil }
            var low = 0, high = rows.count - 1
            while low < high {
                let middle = (low + high) / 2
                if rows[middle].location < line.location { low = middle + 1 } else { high = middle }
            }
            return rows[low].location == line.location ? low : nil
        }

        /// The columns fill the page: each cell on one line when they all fit,
        /// else wrapped, a column with little to say as wide as its words and
        /// the others sharing the rest, none narrower than its longest word
        /// while there is room for them all.
        private mutating func setColumns(width: CGFloat, pad: CGFloat, _ measure: (String, Bool) -> CGFloat) {
            var natural = longest.map { _ in CGFloat(0) }
            for sizes in measurements { for (column, size) in sizes.enumerated() { natural[column] = max(natural[column], size) } }
            self.pad = pad
            widths = natural
            edges = []
            wraps = false
            let count = CGFloat(natural.count), total = natural.reduce(0, +)
            var room = width - 2 * pad * count
            guard total > 0 else { return }
            if total <= room {
                widths = natural.map { $0 + (room - total) * $0 / total }
                edges = widths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1 + 2 * pad) }
                return
            }
            let stepped = { (size: CGFloat) in (size / Self.step).rounded(.up) * Self.step }
            let most = natural.map(stepped)
            // One endless word does not push the other columns off the page.
            let words = longest.map { $0.word.isEmpty ? 0 : measure($0.word, $0.row == 0) }
            var least = zip(words, most).map { min(stepped($0), $1, room / 2) }
            if least.reduce(0, +) > room {
                self.pad = pad * 2 / 3
                room = width - 2 * self.pad * count
            }
            guard room >= Self.narrowest * count else { return }
            let isTight = least.reduce(0, +) > room
            if isTight { least = least.map { min($0, Self.narrowest) } }
            wraps = true
            let shares = Self.shares(of: room, least: least, most: most)
            // On whole points, the last one at the page's edge.
            edges = shares.dropLast().reduce(into: [0]) { $0.append(($0[$0.count - 1] + $1 + 2 * self.pad).rounded()) } + [width]
            widths = zip(edges, edges.dropFirst()).map { $1 - $0 - 2 * self.pad }
        }

        /// `room` in equal parts, but none under its `least` nor over its `most`.
        private static func shares(of room: CGFloat, least: [CGFloat], most: [CGFloat]) -> [CGFloat] {
            let parts = { (share: CGFloat) in zip(least, most).map { min(max(share, $0), $1) } }
            var low: CGFloat = 0, high = room
            for _ in 0..<24 {
                let middle = (low + high) / 2
                if parts(middle).reduce(0, +) > room { high = middle } else { low = middle }
            }
            return parts(low)
        }
    }

    private static let cellAlias = try! NSRegularExpression(pattern: #"\[\[[^\]|]+\|([^\]]+)\]\]"#)
    private static let cellLink = try! NSRegularExpression(pattern: #"\[\[([^\]]+)\]\]"#)
    private static let cellWebLink = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*\)"#)
    private static let cellMarks = try! NSRegularExpression(pattern: #"\*\*|__|~~|`|\\"#)

    /// A cell's words as they read, its Markdown syntax left out.
    static func cellWords(_ raw: String) -> String {
        guard raw.utf8.contains(where: { $0 == 91 || $0 == 42 || $0 == 95 || $0 == 126 || $0 == 96 || $0 == 92 }) else { return raw }
        var shown = raw
        for (pattern, template) in [(cellAlias, "$1"), (cellLink, "$1"), (cellWebLink, "$1"), (cellMarks, "")] {
            shown = pattern.stringByReplacingMatches(in: shown, range: NSRange(location: 0, length: (shown as NSString).length), withTemplate: template)
        }
        return shown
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
        for byline in bylines.reversed() {
            guard let found = xPost(text, byline), line.location < NSMaxRange(found.item) else { continue }
            walks?.post = found
            return cardPart(of: found, line)
        }
        walks?.noPost = NSRange(location: head.location, length: max(0, NSMaxRange(line) - head.location))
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
}
