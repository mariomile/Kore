import Foundation

/// GFM tables: which lines are one, its cells, and how wide its columns are.
extension EditorSyntax {
    private static let tableSeparator = try! NSRegularExpression(pattern: #"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#)

    /// The GFM table holding `line`: a run of rows whose second one is the
    /// `|---|` separator, and which row `line` is. A row may do without its
    /// outer pipes (`a | b`). With `walks`, the lines of a long run that is
    /// no table look for one once.
    static func table(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> (block: NSRange, rows: [NSRange], row: Int)? {
        if let none = walks?.noTable, NSLocationInRange(line.location, none) { return nil }
        let rows = pipedRows(text, line)
        guard let first = rows.first, let last = rows.last else { return nil }
        guard isTable(text, rows) else {
            walks?.noTable = NSUnionRange(first, last)
            return nil
        }
        guard let row = rows.firstIndex(where: { $0.location == line.location }) else { return nil }
        return (NSRange(location: rows[0].location, length: NSMaxRange(rows[rows.count - 1]) - rows[0].location), rows, row)
    }

    private static func isTable(_ text: NSString, _ rows: [NSRange]) -> Bool {
        guard rows.count >= 2, isSeparator(text, rows[1]) else { return false }
        // Without outer pipes a line of words may pass for a header: it is one over as many dashes as it has cells.
        return startsWithPipe(text, rows[0]) || cells(letters(of: text, rows[0])).cells.count == cells(letters(of: text, rows[1])).cells.count
    }

    private static func isSeparator(_ text: NSString, _ row: NSRange) -> Bool {
        // Most rows are words, told by their first letter.
        guard let first = letters(of: text, row).first(where: { !isBlank($0) }), first == 124 || first == 45 || first == 58 else { return false }
        let row = text.substring(with: row).trimmingCharacters(in: .newlines)
        return tableSeparator.firstMatch(in: row, range: NSRange(location: 0, length: (row as NSString).length)) != nil
    }

    private static func startsWithPipe(_ text: NSString, _ row: NSRange) -> Bool {
        var at = row.location
        while at < NSMaxRange(row), case let character = text.character(at: at), character == 32 || character == 9 { at += 1 }
        return at < NSMaxRange(row) && text.character(at: at) == 124
    }

    /// Whether `row` can be of a table without outer pipes: words with a pipe
    /// among them that belongs to no link, and no heading, quote, item or fence.
    private static func isBare(_ text: NSString, _ row: NSRange) -> Bool {
        guard text.range(of: "|", options: .literal, range: row).location != NSNotFound else { return false }
        let letters = letters(of: text, row)
        guard let first = letters.firstIndex(where: { !isBlank($0) }), !cells(letters).pipes.isEmpty else { return false }
        let next = first + 1 < letters.count ? letters[first + 1] : 32
        switch letters[first] {
        case 124, 62: return false // | >
        case 35: return !isBlank(letters[first...].first { $0 != 35 } ?? 32) // # opens a tag too
        case 42, 43, 45: return !isBlank(next) // * + -
        case 96, 126: return next != letters[first] // ` ~
        case 48...57:
            guard let end = letters[first...].firstIndex(where: { !(48...57).contains($0) }) else { return true }
            return !((letters[end] == 46 || letters[end] == 41) && (end + 1 == letters.count || isBlank(letters[end + 1])))
        default: return true
        }
    }

    private static func isRow(_ text: NSString, _ row: NSRange) -> Bool {
        startsWithPipe(text, row) || isBare(text, row)
    }

    /// The whole run of rows around `line`, however long. A table starts at
    /// the header over its dashes; the lines above that are words.
    private static func pipedRows(_ text: NSString, _ line: NSRange) -> [NSRange] {
        guard text.length > 0 else { return [] }
        let own = text.lineRange(for: NSRange(location: min(line.location, text.length - 1), length: 0))
        guard isRow(text, own) else { return [] }
        var above: [NSRange] = [], below: [NSRange] = [own]
        while case let top = above.last ?? own, top.location > 0,
              case let previous = text.lineRange(for: NSRange(location: top.location - 1, length: 0)), isRow(text, previous) { above.append(previous) }
        while case let end = NSMaxRange(below[below.count - 1]), end < text.length,
              case let next = text.lineRange(for: NSRange(location: end, length: 0)), isRow(text, next) { below.append(next) }
        let run = above.reversed() + below
        guard let header = run.indices.dropLast().first(where: { isTable(text, Array(run[$0...($0 + 1)])) }) else { return run }
        return Array(own.location >= run[header].location ? run[header...] : run[..<header])
    }

    /// The side of a column its words hang from.
    enum ColumnSide { case leading, center, trailing }

    /// The sides `:--`, `:-:` and `--:` ask for.
    private static func sides(_ dashes: [unichar]) -> [ColumnSide] {
        cells(dashes).cells.map { cell in
            let marks = dashes[cell.location..<NSMaxRange(cell)].filter { !isBlank($0) }
            return marks.last != 58 ? .leading : marks.first == 58 ? .center : .trailing
        }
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
        /// Where the caret is: a table never starts or stops scrolling under it.
        var caret: Int?
        /// How the table with these rows is drawn: nil when as none.
        var drawn: (_ rows: [NSRange]) -> DrawnTable? = { _ in nil }
    }

    /// A table as it was last drawn: with a scroll, it is wider than the page.
    struct DrawnTable {
        let scroll: TableScroll?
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
        /// The rows with a cell on more than one line of its own (`<br>`).
        private var broken: Set<Int> = []
        /// A run of `|` lines that is no table: not read again on each of them.
        private var refused = NSRange(location: 0, length: 0)
        private(set) var row = 0
        /// Each column's room for words, inside its padding.
        private(set) var widths: [CGFloat] = []
        /// Where the columns start and end; empty when they do not fit the page.
        private(set) var edges: [CGFloat] = []
        /// The padding at each side of a cell.
        private(set) var pad: CGFloat = 0
        /// The side each column hangs from; a column past them is a leading one.
        private(set) var sides: [ColumnSide] = []
        /// The table is wider than the page, or a cell breaks its line: the words wrap inside their columns.
        private(set) var wraps = false
        /// How far the table is scrolled, when its words need more than the page.
        private(set) var scroll: TableScroll?
        /// It would scroll, or stop to, were the caret not in it.
        private var isHeld = false
        var last: Bool { row == rows.count - 1 }
        /// The room over and under the row's words.
        var above: CGFloat { (page?.pad ?? 0) + (row == 0 ? page?.margin ?? 0 : 0) }
        var below: CGFloat { (page?.pad ?? 0) + (last ? page?.margin ?? 0 : 0) }

        /// The room before words `width` wide in `column`, for them to hang from its side.
        func lead(of width: CGFloat, in column: Int) -> CGFloat {
            guard column < sides.count, column < widths.count else { return 0 }
            let room = max(0, widths[column] - width)
            return switch sides[column] {
            case .leading: 0
            case .center: room / 2
            case .trailing: room
            }
        }

        /// The padding after each cell of a row whose words are `drawn` wide,
        /// for the next column to start in its place: a row with fewer cells
        /// than the table has it for the caret past its last pipe too.
        func rooms(after drawn: [CGFloat]) -> [CGFloat] {
            drawn.indices.prefix { $0 < widths.count - 1 }.map { column in
                let next = column + 1 < drawn.count ? drawn[column + 1] : 0
                return max(0, widths[column] - drawn[column] - lead(of: drawn[column], in: column) + 2 * pad + lead(of: next, in: column + 1))
            }
        }

        /// The narrowest column still worth drawing: two letters or so.
        private static let narrowest: CGFloat = 24
        /// Columns of a table that wraps move by this much at a time, so that
        /// a typed letter seldom moves them.
        private static let step: CGFloat = 16
        /// Where a cell wraps in a table that scrolls, its longest word permitting.
        private static let widestSpread: CGFloat = 160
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
                  text.lineRange(for: NSRange(location: lines.location, length: 0)) == lines, EditorSyntax.isRow(text, lines), changed > 0 || EditorSyntax.isTable(text, [lines, NSRange(location: rows[1].location + delta, length: rows[1].length)]) else {
                if !isBeside(lines, in: text, delta: delta) { forget() }
                return .elsewhere
            }
            row = changed
            rows[changed].length = lines.length
            for index in rows.indices.dropFirst(changed + 1) { rows[index].location += delta }
            var page = page
            // The caret is still where it was before the edit.
            if let caret = page.caret, caret >= lines.location { page.caret = max(lines.location, caret + delta) }
            let old = (edges, wraps)
            if read(changed, in: text, page) { setColumns(in: text, on: page) } else { measureAll(text, on: page) }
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
            if lines.location >= end { return lines.location > end || !EditorSyntax.isRow(text, lines) }
            guard NSMaxRange(lines) - delta <= first.location else { return false }
            // The line right over the table, which a newline in it may have left a row.
            let nearest = text.lineRange(for: NSRange(location: first.location + delta - 1, length: 0))
            guard !EditorSyntax.isRow(text, nearest) else { return false }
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
                scroll = page.drawn(found)?.scroll
            }
            // A caret-only restyle needs no grid. The first displayed row
            // measures even the active row, since it can be the widest.
            if !active, row != 1, measurements.isEmpty { measureAll(text, on: page) }
            return true
        }

        /// The caret left the line `line`: the rows of its table to style
        /// again, when the table was only waiting for that to scroll sideways,
        /// or to stop.
        mutating func settle(_ text: NSString, _ line: NSRange, on page: TablePage) -> NSRange? {
            guard text.length > 0, advance(text, line, active: true, on: page), let first = rows.first, let last = rows.last else { return nil }
            let block = NSUnionRange(first, last)
            guard !holdsCaret(text, page) else { return nil }
            if measurements.isEmpty { measureAll(text, on: page) } else if isHeld { setColumns(in: text, on: page) }
            guard let drawn = page.drawn(rows), (drawn.scroll == nil) != (scroll == nil) else { return nil }
            return block
        }

        private func holdsCaret(_ text: NSString, _ page: TablePage) -> Bool {
            guard let caret = page.caret, let first = rows.first, let last = rows.last, caret >= first.location else { return false }
            // At the end of a note that ends with the table, the caret is still in its last row.
            return caret < NSMaxRange(last) || caret == NSMaxRange(last) && caret == text.length && text.character(at: caret - 1) != 10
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
               EditorSyntax.cellWords(raw).split(separator: "\n").contains(where: { CGFloat($0.utf16.count) * Self.thinnest > page.width }) { return page.width }
            let key = (heavy ? "#" : " ") + raw
            if let width = known[key] { return width }
            let width = page.measure(raw, heavy)
            known[key] = width
            return width
        }

        private mutating func measureAll(_ text: NSString, on page: TablePage) {
            measurements = Array(repeating: [], count: rows.count)
            longest = []
            broken = []
            sides = EditorSyntax.sides(EditorSyntax.letters(of: text, rows[1]))
            for index in rows.indices where index != 1 { _ = read(index, in: text, page) }
            setColumns(in: text, on: page, wasDrawn: page.drawn(rows) != nil)
        }

        /// Measures one row's cells; false when a column lost its longest
        /// word with them, and only the other rows can say which is next.
        private mutating func read(_ index: Int, in text: NSString, _ page: TablePage) -> Bool {
            let letters = EditorSyntax.letters(of: text, rows[index])
            let cells = EditorSyntax.cells(letters).cells
            measurements[index] = []
            broken.remove(index)
            for (column, place) in cells.enumerated() {
                let cell = letters[place.location..<NSMaxRange(place)], words = EditorSyntax.cellWords(cell)
                if words.contains(10) { broken.insert(index) }
                let plain = EditorSyntax.hasExtras(cell) ? nil : page.added(words, index == 0)
                measurements[index].append(plain ?? width(of: String(decoding: cell, as: UTF16.self), heavy: index == 0, page))
                if column == longest.count { longest.append(("", "", index)) }
                let length = longest[column].word.utf16.count, isItsOwn = longest[column].row == index
                // A cell no longer than the longest word so far holds no longer one.
                guard isItsOwn || words.count > length else { continue }
                let (word, isAlone) = EditorSyntax.longestWord(words)
                if isItsOwn, word.count < length { return false }
                if isItsOwn || word.count > length {
                    let shown = EditorSyntax.asWritten(String(decoding: word, as: UTF16.self), in: cell)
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
        /// while there is room for them all. When there is none the table is
        /// wider than the page and scrolls. It never starts or stops to while
        /// the caret is in it: until then words may break. Only when not even
        /// that makes room does it start at once: the pipes would show.
        private mutating func setColumns(in text: NSString, on page: TablePage, wasDrawn: Bool = true) {
            let fits = fitColumns(on: page)
            let scrolls = wasDrawn && holdsCaret(text, page) ? scroll != nil || edges.isEmpty && !fits : !fits
            isHeld = scrolls == fits
            guard scrolls else { scroll = nil; return }
            spreadColumns(on: page)
            let shared = scroll ?? TableScroll()
            shared.setColumns(edges, width: page.width)
            scroll = shared
        }

        /// The columns inside the page; false when their words don't fit it whole.
        private mutating func fitColumns(on page: TablePage) -> Bool {
            let (width, pad) = (page.width, page.pad)
            let natural = naturalWidths
            self.pad = pad
            widths = natural
            edges = []
            wraps = false
            let count = CGFloat(natural.count), total = natural.reduce(0, +)
            var room = width - 2 * pad * count
            // With nothing written yet the columns are all as wide.
            guard total > 0 else {
                guard room > 0 else { return false }
                widths = natural.map { _ in room / count }
                edges = widths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1 + 2 * pad) }
                return true
            }
            if total <= room {
                widths = natural.map { $0 + (room - total) * $0 / total }
                edges = widths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1 + 2 * pad) }
                wraps = !broken.isEmpty
                return true
            }
            let words = wordWidths(on: page)
            let most = zip(natural, words).map { max(Self.stepped($0), $1) }
            // One endless word does not push the other columns off the page.
            var least = words.map { min($0, room / 2) }
            if least.reduce(0, +) > room {
                self.pad = pad * 2 / 3
                room = width - 2 * self.pad * count
            }
            guard room >= Self.narrowest * count else { return false }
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
            return !isTight
        }

        /// The columns of a table wider than the page: every word whole, but
        /// for one that would fill half of it, and a long cell wrapped. All of
        /// them a little wider when that leaves a header cut at the page's
        /// edge, which says there is more.
        private mutating func spreadColumns(on page: TablePage) {
            pad = page.pad
            wraps = true
            let between = 2 * pad, natural = naturalWidths
            let least = zip(natural, wordWidths(on: page)).map { size, word in
                max(min(word, page.width / 2 - between), min(Self.stepped(size), Self.widestSpread))
            }
            let titles = measurements.first ?? []
            let isCut = { (more: CGFloat) -> Bool in
                var left: CGFloat = 0
                for (column, width) in least.enumerated() {
                    let room = width + more, right = left + room + between
                    guard right > page.width else { left = right; continue }
                    guard column < titles.count, titles[column] > 0 else { return false }
                    let free = max(0, room - titles[column]), side = column < sides.count ? sides[column] : .leading
                    let start = left + pad + (side == .leading ? 0 : side == .center ? free / 2 : free)
                    return page.width > start + 14 && page.width < start + min(titles[column], room) - 6
                }
                return false
            }
            var more = stride(from: CGFloat(0), to: 40, by: 2).first(where: isCut) ?? 0
            // Words taken out while the caret is in it can leave it narrower than the page.
            let count = CGFloat(least.count)
            more = max(more, (page.width - least.reduce(0, +)) / count - between)
            widths = least.map { $0 + more }
            edges = widths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1 + between) }
        }

        /// Each column's widest cell on one line.
        private var naturalWidths: [CGFloat] {
            var natural = longest.map { _ in CGFloat(0) }
            for sizes in measurements { for (column, size) in sizes.enumerated() { natural[column] = max(natural[column], size) } }
            return natural
        }

        /// Each column's longest word, in the header's weight: any word may be bold.
        private mutating func wordWidths(on page: TablePage) -> [CGFloat] {
            longest.map { $0.word.isEmpty ? 0 : Self.stepped(width(of: $0.raw, heavy: true, page) + Self.slack) }
        }

        private static func stepped(_ size: CGFloat) -> CGFloat { (size / step).rounded(.up) * step }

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

    /// Whether a cell may show more than its words: a pill (`#`, `@`, a day,
    /// a web link), a picture, less (a comment, a footnote's number), or some of
    /// them in another face (bold, code).
    fileprivate static func hasExtras(_ cell: ArraySlice<unichar>) -> Bool {
        var before: unichar = 0
        for letter in cell {
            switch letter {
            case 35, 37, 42, 64, 94, 96: return true
            case 40 where before == 93, 45 where (48...57).contains(before), 91 where before == 33, 61 where before == 61, 95 where before == 95: return true
            default: break
            }
            before = letter
        }
        return false
    }

    /// `word` with its marks when it is code in `cell`, whose letters are wider.
    fileprivate static func asWritten(_ word: String, in cell: ArraySlice<unichar>) -> String {
        guard cell.contains(96) else { return word }
        let raw = String(decoding: cell, as: UTF16.self)
        let isCode = code.matches(in: raw, range: NSRange(location: 0, length: cell.count)).contains { (raw as NSString).substring(with: $0.range).contains(word) }
        return isCode ? "`\(word)`" : word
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
    /// marks around bold, struck and code words as nothing, a `<br>` as a new line.
    static func cellWords(_ raw: ArraySlice<unichar>) -> ArraySlice<unichar> {
        guard raw.contains(where: { $0 == 91 || $0 == 42 || $0 == 95 || $0 == 126 || $0 == 96 || $0 == 92 || $0 == 60 }) else { return raw }
        var breaks = breaks(in: raw)[...]
        var linked: [unichar] = []
        linked.reserveCapacity(raw.count)
        var at = raw.startIndex
        while at < raw.endIndex {
            // One inside a link's address went with it.
            breaks = breaks.drop { $0.lowerBound < at }
            if let next = breaks.first, next.lowerBound == at {
                linked.append(10)
                at = next.upperBound
            } else if raw[at] == 91, let link = link(in: raw, at: at) {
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

    /// Where a cell breaks its line: each `<br>`, `<br/>` or `<br />` outside code.
    static func breaks(in raw: ArraySlice<unichar>) -> [Range<Int>] {
        guard raw.contains(60) else { return [] }
        var found: [Range<Int>] = [], at = raw.startIndex, inCode = false
        while at < raw.endIndex {
            if raw[at] == 96 { inCode.toggle() }
            guard !inCode, raw[at] == 60, at + 3 < raw.endIndex, raw[at + 1] | 32 == 98, raw[at + 2] | 32 == 114 else { at += 1; continue }
            var end = at + 3
            while end < raw.endIndex, isBlank(raw[end]) { end += 1 }
            if end < raw.endIndex, raw[end] == 47 { end += 1 }
            guard end < raw.endIndex, raw[end] == 62 else { at += 1; continue }
            found.append(at..<end + 1)
            at = end + 1
        }
        return found
    }

    /// A row's cells for a line of words that sums it up: their own pipes as
    /// written, a break as a space.
    static func cellTexts(_ row: String) -> [String] {
        let letters = Array(row.utf16)
        return cells(letters).cells.map { cell in
            var shown: [unichar] = [], at = cell.location
            for next in breaks(in: letters[cell.location..<NSMaxRange(cell)]) {
                shown += letters[at..<next.lowerBound] + [32]
                at = next.upperBound
            }
            shown += letters[at..<NSMaxRange(cell)]
            return String(decoding: shown, as: UTF16.self).replacingOccurrences(of: "\\|", with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    /// The table that starts at `lines[index]`: its rows as written, the
    /// second one its dashes, and the side of each of its columns.
    static func table(in lines: [String], at index: Int) -> (rows: [String], sides: [ColumnSide])? {
        guard index + 1 < lines.count, lines[index].contains("|"), lines[index + 1].contains("-") else { return nil }
        let end = lines[index...].firstIndex { !$0.contains("|") } ?? lines.endIndex
        let text = lines[index..<max(end, index + 2)].joined(separator: "\n") as NSString
        guard let table = table(text, text.lineRange(for: NSRange(location: 0, length: 0))), table.row == 0 else { return nil }
        let rows = table.rows.map { text.substring(with: $0).trimmingCharacters(in: .newlines) }
        return (rows, sides(Array(rows[1].utf16)))
    }

    /// The same table's words, without the dashes, and how many lines it
    /// takes. For the previews of a note.
    static func tableTexts(_ lines: [String], at index: Int) -> (rows: [[String]], count: Int)? {
        table(in: lines, at: index).map { table in
            (table.rows.enumerated().filter { $0.offset != 1 }.map { cellTexts($0.element) }, table.rows.count)
        }
    }

    /// `lines` with each table row as its words, the dashes gone; code stays as it is.
    static func tablesAsWords(_ lines: [String]) -> [String] {
        var out: [String] = [], index = 0, isCode = false
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { isCode.toggle() }
            if !isCode, let table = tableTexts(lines, at: index) {
                out += table.rows.map { $0.filter { !$0.isEmpty }.joined(separator: "  ·  ") }
                index += table.count
            } else {
                out.append(lines[index])
                index += 1
            }
        }
        return out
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

    /// A table row's cells, between its pipes (an escaped `\|` and the one of
    /// `[[Note|label]]` stay in their cell), from the start of the row; the
    /// pipes' offsets too.
    static func tableCells(_ row: String) -> (cells: [NSRange], pipes: [Int]) { cells(Array(row.utf16)) }

    /// The column of the cell at `place`, in the row it is in.
    static func column(at place: Int, in text: NSString) -> Int {
        let row = text.lineRange(for: NSRange(location: place, length: 0))
        let cells = tableCells(text.substring(with: row)).cells
        return cells.firstIndex { place - row.location <= NSMaxRange($0) } ?? max(0, cells.count - 1)
    }

    /// Where the words of `cell` stand in `text`, the spaces around them left
    /// out; an empty cell's place is after its first space. A space typed at
    /// their end is one of them up to `caret`: it shows.
    static func words(ofCell cell: NSRange, in text: NSString, caret: Int? = nil) -> NSRange {
        let letters = CharacterSet(charactersIn: " \t").inverted, first = text.rangeOfCharacter(from: letters, range: cell).location
        let words = first == NSNotFound ? NSRange(location: cell.location + min(1, cell.length), length: 0)
            : NSRange(location: first, length: NSMaxRange(text.rangeOfCharacter(from: letters, options: .backwards, range: cell)) - first)
        guard let caret, caret > NSMaxRange(words), caret <= NSMaxRange(cell) else { return words }
        return NSRange(location: words.location, length: caret - words.location)
    }

    /// The cells of the row `content` of `text`, each with its words. A `caret`
    /// past the row's last pipe is in one more, which a letter typed there opens.
    static func cellWords(in content: NSRange, of text: NSString, caret: Int? = nil) -> [(cell: NSRange, words: NSRange)] {
        var found = tableCells(text.substring(with: content)).cells.map { cell in
            let cell = NSRange(location: content.location + cell.location, length: cell.length)
            return (cell: cell, words: words(ofCell: cell, in: text, caret: caret))
        }
        if let caret, let last = found.last, caret > NSMaxRange(last.cell) {
            let next = NSRange(location: caret, length: 0)
            found.append((next, next))
        }
        return found
    }

    /// `offset`, off the pipes and the spaces around `words`, a row's, when it
    /// is among them: at the edge of the nearest words that way.
    static func place(_ offset: Int, among words: [NSRange], forward: Bool) -> Int {
        guard !words.contains(where: { offset >= $0.location && offset <= NSMaxRange($0) }) else { return offset }
        return forward ? words.first { $0.location >= offset }?.location ?? words.last.map(NSMaxRange) ?? offset
            : words.last { NSMaxRange($0) <= offset }.map(NSMaxRange) ?? words.first?.location ?? offset
    }

    private static func cells(_ row: [unichar]) -> (cells: [NSRange], pipes: [Int]) {
        var pipes: [Int] = []
        var at = 0
        while at < row.count {
            if row[at] == 92 { at += 2; continue } // a backslash escapes the next character
            if row[at] == 91, let end = linkEnd(row, at) { at = end; continue }
            if row[at] == 124 { pipes.append(at) }
            at += 1
        }
        var cells: [NSRange] = []
        // A row may leave off its opening pipe, and its closing one.
        if let first = pipes.first, row[..<first].contains(where: { !isBlank($0) }) { cells.append(NSRange(location: 0, length: first)) }
        for (open, close) in zip(pipes, pipes.dropFirst()) { cells.append(NSRange(location: open + 1, length: close - open - 1)) }
        if let last = pipes.last, row[(last + 1)...].contains(where: { !isBlank($0) }) {
            cells.append(NSRange(location: last + 1, length: row.count - last - 1))
        }
        return (cells, pipes)
    }

    /// Past the `]]` of the `[[Note]]` that opens at `start`, nil where none does.
    private static func linkEnd(_ row: [unichar], _ start: Int) -> Int? {
        guard start + 1 < row.count, row[start + 1] == 91 else { return nil }
        var at = start + 2
        while at + 1 < row.count, row[at] != 91 {
            if row[at] == 93 { return row[at + 1] == 93 ? at + 2 : nil }
            at += 1
        }
        return nil
    }
}
