import Foundation

/// GFM tables: which lines are one, its cells, and how wide its columns are.
extension EditorSyntax {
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

    /// What a table's columns share out.
    struct TablePage {
        let width: CGFloat
        /// The padding at each side of a cell, and above and below it.
        let pad: CGFloat
        /// The room over the first row and under the last, outside the table.
        let margin: CGFloat
        /// How wide a cell's words read on one line, `heavy` in the header's weight.
        let measure: (_ raw: String, _ heavy: Bool) -> CGFloat
        /// The same for words with no pill, comment or number among them, added
        /// up letter by letter: many times quicker, and as good for telling
        /// which cell is the widest. Nil when they have to be measured.
        var added: (_ words: ArraySlice<unichar>, _ heavy: Bool) -> CGFloat? = { _, _ in nil }
    }

    /// The rows and column widths of the table styled last, measured once for
    /// as long as it and the page's width stay as they are. An edit inside one
    /// row (`edit`) measures that row alone. Start a new one when the text's
    /// size changes.
    struct TableLayout {
        private(set) var rows: [NSRange] = []
        /// The page the columns were shared over.
        private var page: TablePage?
        /// Every cell measured so far: a table whose rows moved reads them again.
        private var known: [String: CGFloat] = [:]
        private var measurements: [[CGFloat]] = []
        /// Each column's longest word, its Markdown where it is its cell's only
        /// one (a link's pill is wider than its letters), and the row it is in.
        private var longest: [(word: String, raw: String, row: Int)] = []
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
        /// The room over and under the row's words.
        var above: CGFloat { (page?.pad ?? 0) + (row == 0 ? page?.margin ?? 0 : 0) }
        var below: CGFloat { (page?.pad ?? 0) + (last ? page?.margin ?? 0 : 0) }

        /// The narrowest column still worth drawing: two letters or so.
        private static let narrowest: CGFloat = 24
        /// Columns of a table that wraps move by this much at a time, so that
        /// a typed letter seldom moves them.
        private static let step: CGFloat = 16
        /// What a word may draw beyond its letters: a tag's pill, a slanted end.
        private static let slack: CGFloat = 4
        /// Less than any run of words takes for each letter.
        private static let thinnest: CGFloat = 4
        /// How many cells' widths are kept from one table to the next.
        private static let mostKnown = 20_000

        /// What an edit did to the table: nothing it knows of, new words in
        /// one row, or new words that moved the columns of every row.
        enum Change { case elsewhere, words, columns }

        /// Takes in an edit that made the text `delta` longer and left it with
        /// the lines `lines`. After `elsewhere` the table is as it was, or is
        /// read again when it is next asked for.
        mutating func edit(_ text: NSString, _ lines: NSRange, delta: Int, on page: TablePage) -> Change {
            refused = NSRange(location: 0, length: 0)
            guard !measurements.isEmpty, page.width == self.page?.width else { forget(); return .elsewhere }
            guard let changed = index(of: lines), changed != 1, rows[changed].length + delta == lines.length,
                  text.lineRange(for: NSRange(location: lines.location, length: 0)) == lines, EditorSyntax.startsWithPipe(text, lines) else {
                if !isBeside(lines, in: text, delta: delta) { forget() }
                return .elsewhere
            }
            row = changed
            rows[changed].length = lines.length
            for index in rows.indices.dropFirst(changed + 1) { rows[index].location += delta }
            let old = (edges, wraps)
            if read(changed, in: text, page) { setColumns(on: page) } else { measureAll(text, on: page) }
            return old == (edges, wraps) ? .words : .columns
        }

        /// The runs of `|` rows to style again after an edit that did `change`:
        /// of those that `lines` are in or next to, the ones whose columns may
        /// have moved, and the ones that `turned`, made a table by the edit or
        /// ended as one. `isDrawn` tells if a row was last styled as a table's.
        func rows(after change: Change, touching lines: NSRange, in text: NSString, isDrawn: (_ row: NSRange) -> Bool) -> [(range: NSRange, turned: Bool)] {
            guard change != .words else { return [] }
            var found: [(range: NSRange, turned: Bool)] = [], seen = NSRange(location: 0, length: 0)
            for end in [lines.location, max(lines.location, NSMaxRange(lines) - 1)] where !NSLocationInRange(end, seen) {
                let run = EditorSyntax.pipedRows(text, NSRange(location: end, length: 0))
                guard let first = run.first, let last = run.last else { continue }
                seen = NSUnionRange(first, last)
                let isTable = EditorSyntax.isTable(text, run)
                // Every row is asked: those under the screen may still wait for the look of the edit before.
                let turned = run.contains { isDrawn($0) != isTable }
                let isAsMeasured = change == .elsewhere && !measurements.isEmpty && rows == run
                if turned || isTable && !isAsMeasured { found.append((seen, turned)) }
            }
            return found
        }

        /// Whether the edit left the table whole, over it or under it; the
        /// rows move along with the text.
        private mutating func isBeside(_ lines: NSRange, in text: NSString, delta: Int) -> Bool {
            guard let first = rows.first, let end = rows.last.map(NSMaxRange), lines.length > 0 else { return false }
            if lines.location >= end { return lines.location > end || !EditorSyntax.startsWithPipe(text, lines) }
            guard NSMaxRange(lines) - delta <= first.location else { return false }
            // The line right over the table, which a newline in it may have left with a pipe first.
            let nearest = text.lineRange(for: NSRange(location: first.location + delta - 1, length: 0))
            guard !EditorSyntax.startsWithPipe(text, nearest) else { return false }
            for index in rows.indices { rows[index].location += delta }
            return true
        }

        /// Moves to the table row `line`; false when it is in no table.
        mutating func advance(_ text: NSString, _ line: NSRange, active: Bool, on page: TablePage) -> Bool {
            if page.width != self.page?.width { forget() }
            self.page = page
            if row + 1 < rows.count, rows[row + 1].location == line.location {
                row += 1
            } else if let own = index(of: line) {
                row = own
            } else {
                guard !NSLocationInRange(line.location, refused) else { return false }
                let found = EditorSyntax.pipedRows(text, line)
                guard let own = found.firstIndex(where: { $0.location == line.location }) else { return false }
                guard EditorSyntax.isTable(text, found) else {
                    refused = NSRange(location: found[0].location, length: NSMaxRange(found[found.count - 1]) - found[0].location)
                    return false
                }
                forget()
                self.page = page
                rows = found
                row = own
            }
            // A caret-only restyle needs no grid. The first displayed row
            // measures even the active row, since it can be the widest.
            if !active, row != 1, measurements.isEmpty { measureAll(text, on: page) }
            return true
        }

        /// Starts over on the next row asked for; the cells it measured stay known.
        private mutating func forget() {
            let known = known.count > Self.mostKnown ? [:] : known
            self = TableLayout()
            self.known = known
        }

        private mutating func width(of raw: String, heavy: Bool, _ page: TablePage) -> CGFloat {
            // Words that surely run past the page need no exact measure, which
            // costs the most on just these.
            if CGFloat(raw.utf8.count) * Self.thinnest > page.width, !raw.contains("%%"),
               CGFloat(EditorSyntax.cellWords(raw).utf16.count) * Self.thinnest > page.width { return page.width }
            let key = (heavy ? "#" : " ") + raw
            if let width = known[key] { return width }
            let width = page.measure(raw, heavy)
            known[key] = width
            return width
        }

        private mutating func measureAll(_ text: NSString, on page: TablePage) {
            measurements = Array(repeating: [], count: rows.count)
            longest = []
            for index in rows.indices where index != 1 { _ = read(index, in: text, page) }
            setColumns(on: page)
        }

        /// Measures one row's cells; false when a column lost its longest
        /// word with them, and only the other rows can say which is next.
        private mutating func read(_ index: Int, in text: NSString, _ page: TablePage) -> Bool {
            let letters = EditorSyntax.letters(of: text, rows[index])
            let cells = EditorSyntax.cells(letters).cells
            measurements[index] = []
            for (column, place) in cells.enumerated() {
                let cell = letters[place.location..<NSMaxRange(place)], words = EditorSyntax.cellWords(cell)
                let plain = EditorSyntax.hasExtras(cell) ? nil : page.added(words, index == 0)
                measurements[index].append(plain ?? width(of: String(decoding: cell, as: UTF16.self), heavy: index == 0, page))
                if column == longest.count { longest.append(("", "", index)) }
                let length = longest[column].word.utf16.count, isItsOwn = longest[column].row == index
                // A cell no longer than the longest word so far holds no longer one.
                guard isItsOwn || words.count > length else { continue }
                let (word, isAlone) = EditorSyntax.longestWord(words)
                if isItsOwn, word.count < length { return false }
                if isItsOwn || word.count > length {
                    let shown = String(decoding: word, as: UTF16.self)
                    longest[column] = (shown, isAlone ? String(decoding: cell, as: UTF16.self) : shown, index)
                }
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
        private mutating func setColumns(on page: TablePage) {
            let (width, pad) = (page.width, page.pad)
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
            // In the header's weight: any word may be bold.
            let words = longest.map { $0.word.isEmpty ? 0 : stepped(self.width(of: $0.raw, heavy: true, page) + Self.slack) }
            let most = zip(natural, words).map { max(stepped($0), $1) }
            // One endless word does not push the other columns off the page.
            var least = words.map { min($0, room / 2) }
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
            var stops: [CGFloat] = [0]
            for share in shares.dropLast() { stops.append((stops[stops.count - 1] + share + 2 * self.pad).rounded()) }
            stops.append(width)
            edges = stops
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

    /// The letters of `line`, its line break left out.
    fileprivate static func letters(of text: NSString, _ line: NSRange) -> [unichar] {
        var letters = [unichar](repeating: 0, count: line.length)
        text.getCharacters(&letters, range: line)
        while let last = letters.last, last == 10 || last == 13 { letters.removeLast() }
        return letters
    }

    /// Whether a cell may show more than its words: a pill (`#`, a web link),
    /// or less (a comment, a footnote's number).
    fileprivate static func hasExtras(_ cell: ArraySlice<unichar>) -> Bool {
        var before: unichar = 0
        for letter in cell {
            if letter == 35 || letter == 37 || letter == 94 || (letter == 40 && before == 93) { return true }
            before = letter
        }
        return false
    }

    /// The longest run of letters, and whether it is the only one.
    fileprivate static func longestWord(_ words: ArraySlice<unichar>) -> (word: ArraySlice<unichar>, isAlone: Bool) {
        var longest = words.startIndex..<words.startIndex, start = words.startIndex, count = 0
        for at in words.startIndex...words.endIndex where at == words.endIndex || isBlank(words[at]) {
            if at > start { count += 1 }
            if at - start > longest.count { longest = start..<at }
            start = at + 1
        }
        return (words[longest], count == 1)
    }

    private static func isBlank(_ letter: unichar) -> Bool {
        letter == 32 || (letter >= 9 && letter <= 13) || letter == 0xA0 || letter == 0x3000 || (letter >= 0x2000 && letter <= 0x200A)
    }

    /// A cell's words as they read, its Markdown syntax left out.
    static func cellWords(_ raw: String) -> String {
        String(decoding: cellWords(Array(raw.utf16)[...]), as: UTF16.self)
    }

    /// `[[target|alias]]` and `[words](address)` read as their words, the
    /// marks around bold, struck and code words as nothing.
    static func cellWords(_ raw: ArraySlice<unichar>) -> ArraySlice<unichar> {
        guard raw.contains(where: { $0 == 91 || $0 == 42 || $0 == 95 || $0 == 126 || $0 == 96 || $0 == 92 }) else { return raw }
        var linked: [unichar] = []
        linked.reserveCapacity(raw.count)
        var at = raw.startIndex
        while at < raw.endIndex {
            if raw[at] == 91, let link = link(in: raw, at: at) {
                linked += raw[link.words]
                at = link.end
            } else {
                linked.append(raw[at])
                at += 1
            }
        }
        var shown: [unichar] = []
        shown.reserveCapacity(linked.count)
        at = 0
        while at < linked.count {
            let letter = linked[at]
            if letter == 96 || letter == 92 {
                at += 1
            } else if letter == 42 || letter == 95 || letter == 126, at + 1 < linked.count, linked[at + 1] == letter {
                at += 2
            } else {
                shown.append(letter)
                at += 1
            }
        }
        return shown[...]
    }

    /// The link that opens at the `[` at `start`: what it shows, and where it ends.
    private static func link(in raw: ArraySlice<unichar>, at start: Int) -> (words: Range<Int>, end: Int)? {
        guard let close = raw[start...].firstIndex(of: 93), close + 1 < raw.endIndex else { return nil }
        if raw[start + 1] == 91, raw[close + 1] == 93, close > start + 2 {
            let words = start + 2..<close
            if let pipe = raw[words].firstIndex(of: 124), pipe > words.lowerBound, pipe + 1 < close { return (pipe + 1..<close, close + 2) }
            return (words, close + 2)
        }
        guard close > start + 1, raw[close + 1] == 40, let end = raw[close...].firstIndex(of: 41) else { return nil }
        return (start + 1..<close, end + 1)
    }

    /// A table row's cells, between its pipes (an escaped `\|` stays in
    /// its cell), from the start of the row; the pipes' offsets too.
    static func tableCells(_ row: String) -> (cells: [NSRange], pipes: [Int]) { cells(Array(row.utf16)) }

    /// Where the words of `cell` stand in `text`, the spaces around them left
    /// out; an empty cell's place is after its first space.
    static func words(ofCell cell: NSRange, in text: NSString) -> NSRange {
        let letters = CharacterSet(charactersIn: " \t").inverted, first = text.rangeOfCharacter(from: letters, range: cell).location
        guard first != NSNotFound else { return NSRange(location: cell.location + min(1, cell.length), length: 0) }
        return NSRange(location: first, length: NSMaxRange(text.rangeOfCharacter(from: letters, options: .backwards, range: cell)) - first)
    }

    private static func cells(_ row: [unichar]) -> (cells: [NSRange], pipes: [Int]) {
        var pipes: [Int] = []
        var at = 0
        while at < row.count {
            if row[at] == 92 { at += 2; continue } // a backslash escapes the next character
            if row[at] == 124 { pipes.append(at) }
            at += 1
        }
        var cells: [NSRange] = []
        for (open, close) in zip(pipes, pipes.dropFirst()) { cells.append(NSRange(location: open + 1, length: close - open - 1)) }
        // A row may leave off its closing pipe.
        if let last = pipes.last, row[(last + 1)...].contains(where: { !isBlank($0) }) {
            cells.append(NSRange(location: last + 1, length: row.count - last - 1))
        }
        return (cells, pipes)
    }
}
