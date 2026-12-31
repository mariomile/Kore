import Foundation

/// What a key may do in a table and beside one, on both apps. Its pipes and
/// the lines of its rows are out of sight, and no delete takes them: a cell
/// gives its words, and at their edge the caret steps as the page shows it.
///
/// Foundation only: text in, an edit out.
enum TableKeys {
    typealias Edit = BlockGaps.Edit

    /// The delete of `range`, which starts or ends at `caret`, where a table
    /// is in its way. Nil when the plain delete may go on: no table is near,
    /// or a cell gives `range` as it is.
    static func deleting(_ range: NSRange, from caret: Int, in text: NSString) -> Edit? {
        // Words that go from elsewhere, as those dragged away, are no key's.
        guard range.length > 0, caret == range.location || caret == NSMaxRange(range) else { return nil }
        let line = NoteLine(at: caret, in: text), isBack = range.location < caret
        if let row = Row(line.range, in: text) {
            return isBack ? row.backspace(range, from: caret) : row.delete(range, from: caret)
        }
        if isBack { return range.location < line.range.location ? backspace(under: line, taking: range, in: text) : nil }
        return NSMaxRange(range) > line.wordsEnd ? delete(over: line, from: caret, taking: range, in: text) : nil
    }

    /// The words of each cell, the dashes passed over: where Tab stops. With
    /// `selection`, only of the rows it touches.
    static func words(in rows: [NSRange], of text: NSString, touching selection: NSRange? = nil) -> [NSRange] {
        rows.indices.filter { row in
            row != Row.dashes && selection.map { NSIntersectionRange($0, rows[row]).length > 0 } != false
        }.flatMap { Row($0, of: rows, in: text)?.cells.map(\.words) ?? [] }
    }

    /// Where a caret that came to the row of dashes under a table's header goes,
    /// as they are out of sight: on to the row past them when it came from above,
    /// at the same place in the same column, else back up to the header. Past the
    /// row's last pipe or before its first, the arrow went right or left: on to
    /// the next cell. Nil elsewhere, and for a row of dashes being written.
    static func pastDashes(_ caret: Int, from last: Int?, in text: NSString) -> Int? {
        let line = NoteLine(at: caret, in: text)
        guard let table = EditorSyntax.table(text, line.range), table.row == Row.dashes, !line.isLiteral,
              last.map({ $0 >= line.range.location && $0 <= line.end }) != true else { return nil }
        let isDown = last.map { $0 < line.range.location } ?? false
        if isDown, table.rows.count <= Row.dashes + 1 {
            return NSMaxRange(line.range) > line.wordsEnd ? NSMaxRange(line.range) : last
        }
        guard let to = Row(isDown ? Row.dashes + 1 : 0, of: table.rows, in: text) else { return nil }
        // Coming from below, the caret stands in the same column too.
        let from = last.flatMap { last in Row(BlockModel.line(at: last, in: text), in: text).map { ($0, last) } }
        if isDown, let (row, last) = from, last >= NSMaxRange(row.cells[row.cells.count - 1].cell) { return to.cells[0].words.location }
        if !isDown, let (row, last) = from, last <= row.cells[0].cell.location { return to.end }
        let column = from.map { row, last in row.cells.firstIndex { last <= NSMaxRange($0.cell) } ?? row.cells.count - 1 } ?? to.cells.count - 1
        let words = to.cells[min(column, to.cells.count - 1)].words
        let place = words.location + min(words.length, from.map { row, last in max(0, last - row.cells[column].words.location) } ?? words.length)
        // Never inside a letter of two characters, as an emoji is.
        return place < NSMaxRange(words) ? text.rangeOfComposedCharacterSequence(at: place).location : place
    }

    /// Whether a pipe typed at `caret` would cut a cell in two: between two of
    /// the row's own pipes, not in a link, where it starts the words shown, nor
    /// after a backslash that escapes it (an odd run of them; after an even
    /// one the pipe is bare). A row still being written by hand has none after it.
    static func isInCell(_ caret: Int, in text: NSString) -> Bool {
        let line = NoteLine(at: caret, in: text)
        guard let table = EditorSyntax.table(text, line.range), table.row != Row.dashes, !line.isLiteral else { return false }
        let row = text.substring(with: line.range) as NSString, at = caret - line.range.location, pipes = EditorSyntax.tableCells(row as String).pipes
        // One more pipe there is one more that cuts, unless a link holds it or a backslash escapes it.
        return pipes.contains { $0 >= at } && EditorSyntax.tableCells(row.replacingCharacters(in: NSRange(location: at, length: 0), with: "|")).pipes.count > pipes.count
    }

    /// `isInCell` for a pipe typed over `selection` that stays in the words of
    /// one cell. Over several cells, `clearing` writes the pipe as a letter.
    static func isInCell(replacing selection: NSRange, in text: NSString) -> Bool {
        guard selection.length > 0 else { return isInCell(selection.location, in: text) }
        guard let table = EditorSyntax.table(text, NoteLine(at: selection.location, in: text).range) else { return false }
        return words(in: table.rows, of: text, touching: selection).contains { $0.holds(selection) } && isInCell(selection.location, in: text)
    }

    // MARK: Over several cells

    /// What goes of a `selection` that reaches over the edge of a cell, with
    /// `typed` in its place: its words, and every pipe and row stays. Nil when
    /// all of it goes, as anywhere: in one cell, over whole rows under the
    /// header, over a whole table and away from one.
    static func clearing(_ selection: NSRange, typing typed: String = "", in text: NSString) -> Edit? {
        guard selection.length > 0 else { return nil }
        let first = reached(at: selection.location, by: selection, in: text), last = reached(at: NSMaxRange(selection) - 1, by: selection, in: text)
        guard let table = first ?? last else { return nil }
        if first?.location == last?.location, isPlain(selection, in: table.rows, typing: typed, of: text) { return nil }
        var edits = first.map { cleared($0.rows, by: selection, in: text) } ?? []
        // Of the lines before and after, the newlines that hold the table apart stay.
        var start = first.map { NSMaxRange($0.rows[$0.rows.count - 1]) } ?? selection.location, end = last?.location ?? NSMaxRange(selection)
        let isNewline = { (place: Int) in [10, 13].contains(text.character(at: place)) }
        if first != nil { while start < end, isNewline(start) { start += 1 } }
        if last != nil { while start < end, isNewline(end - 1) { end -= 1 } }
        if start < end { edits.append(Edit(range: NSRange(location: start, length: end - start), text: "", caret: start)) }
        if let last, last.location != first?.location { edits += cleared(last.rows, by: selection, in: text) }
        // Only pipes and spaces: a letter goes after the words before them.
        let head = edits.first ?? stay(Row(BlockModel.line(at: selection.location, in: text), in: text)
            .map { EditorSyntax.place(selection.location, among: $0.cells.map(\.words), forward: false) } ?? selection.location)
        let into = head.caret - head.range.location, letters = head.text as NSString
        // Written in a cell, a pipe is a letter of it: one after a backslash of its own already is.
        let slashes = (text.substring(to: head.range.location) + letters.substring(to: into)).reversed().prefix { $0 == "\\" }.count
        let word = typed == "|" && first != nil && slashes.isMultiple(of: 2) ? "\\|" : typed
        let written = Edit(range: head.range, text: letters.substring(to: into) + word + letters.substring(from: into), caret: head.caret + (word as NSString).length)
        guard let whole = BlockOps.merged(([written] + edits.dropFirst()).map { ($0.range, $0.text) }, in: text) else { return nil }
        return Edit(range: whole.range, text: whole.replacement, caret: written.caret)
    }

    /// The rows of the table at `place`, unless `selection` takes all of them.
    private static func reached(at place: Int, by selection: NSRange, in text: NSString) -> (location: Int, rows: [NSRange])? {
        let line = BlockModel.line(at: place, in: text)
        guard let table = EditorSyntax.table(text, line), !NoteLine(line, in: text).isLiteral,
              let first = Row(0, of: table.rows, in: text)?.cells.first?.cell, let last = Row(table.rows.count - 1, of: table.rows, in: text)?.cells.last?.cell else { return nil }
        let isWhole = selection.location <= max(table.block.location, first.location - 1)
            && (NSMaxRange(selection) > NSMaxRange(last) || NSMaxRange(selection) >= NoteLine(table.rows[table.rows.count - 1], in: text).wordsEnd)
        return isWhole ? nil : (table.block.location, table.rows)
    }

    /// Whether `selection` stays in one cell's words, or a delete takes whole rows under the header.
    private static func isPlain(_ selection: NSRange, in rows: [NSRange], typing typed: String, of text: NSString) -> Bool {
        let held = rows.indices.filter { NSIntersectionRange(rows[$0], selection).length > 0 }
        guard let first = held.first, let last = held.last else { return false }
        if first == last, Row(first, of: rows, in: text)?.cells.contains(where: { $0.words.holds(selection) }) == true { return true }
        return typed.isEmpty && first > Row.dashes && selection.location == rows[first].location && NSMaxRange(selection) == NSMaxRange(rows[last])
    }

    private static func cleared(_ rows: [NSRange], by selection: NSRange, in text: NSString) -> [Edit] {
        rows.indices.filter { $0 != Row.dashes && NSIntersectionRange(rows[$0], selection).length > 0 }
            .flatMap { Row($0, of: rows, in: text)?.clearing(selection) ?? [] }
    }

    // MARK: Beside a table

    /// At the start of `line`: the caret goes up into the last cell of a table
    /// right above, an empty line goes with it, and words stay out of the table.
    private static func backspace(under line: NoteLine, taking range: NSRange, in text: NSString) -> Edit? {
        let above = NoteLine(at: line.range.location - 1, in: text), beside = neighbour(above, back: true, in: text)
        guard let end = Row(beside.range, in: text)?.end else {
            // By word it reached the table over empty lines: they go first, one a key.
            return isRow(at: range.location, in: text) ? Edit(range: above.newline, text: "", caret: above.end) : nil
        }
        guard BlockGaps.isBlank(text, line.range) else { return stay(end) }
        if NSMaxRange(line.range) == line.end {
            return Edit(range: NSRange(location: beside.end, length: line.end - beside.end), text: "", caret: end)
        }
        // One empty line stays, to keep the table apart from what follows.
        let isOnly = above.range == beside.range && !BlockGaps.isBlank(text, BlockModel.line(at: NSMaxRange(line.range), in: text))
        return isOnly ? stay(end) : Edit(range: line.range, text: "", caret: end)
    }

    /// At the end of `line`'s words: a table right under it stays there, and the caret
    /// on an empty line goes down into its first cell.
    private static func delete(over line: NoteLine, from caret: Int, taking range: NSRange, in text: NSString) -> Edit? {
        guard NSMaxRange(line.range) < text.length else { return nil }
        let under = NoteLine(at: NSMaxRange(line.range), in: text)
        guard let cell = Row(neighbour(under, back: false, in: text).range, in: text)?.cells.first else {
            return isRow(at: NSMaxRange(range) - 1, in: text) ? Edit(range: line.newline, text: "", caret: caret) : nil
        }
        guard BlockGaps.isBlank(text, line.range) else {
            return Edit(range: NSRange(location: caret, length: max(0, line.wordsEnd - caret)), text: "", caret: caret)
        }
        // The break under a block above stays, out of sight once the caret leaves it.
        if BlockGaps.isBreak(line.range, in: text) { return stay(cell.words.location) }
        return Edit(range: line.range, text: "", caret: cell.words.location - line.range.length)
    }

    /// `line`, or the one past it when it is the break that keeps two blocks apart.
    private static func neighbour(_ line: NoteLine, back: Bool, in text: NSString) -> NoteLine {
        guard BlockGaps.isBlank(text, line.range), BlockGaps.isBreak(line.range, in: text) else { return line }
        return NoteLine(at: back ? line.range.location - 1 : NSMaxRange(line.range), in: text)
    }

    private static func isRow(at location: Int, in text: NSString) -> Bool {
        Row(BlockModel.line(at: location, in: text), in: text) != nil
    }

    private static func stay(_ caret: Int) -> Edit { Edit(range: NSRange(location: caret, length: 0), text: "", caret: caret) }

    // MARK: In a row

    private struct Row {
        /// The place of the line of dashes among a table's rows.
        static let dashes = 1

        /// Each cell from pipe to pipe, and its words.
        let cells: [(cell: NSRange, words: NSRange)]
        private let rows: [NSRange], index: Int
        private let text: NSString

        /// Nil where `line` is no row, or one begun with a single pipe.
        init?(_ line: NSRange, in text: NSString) {
            guard let table = EditorSyntax.table(text, line), !NoteLine(line, in: text).isLiteral else { return nil }
            self.init(table.row, of: table.rows, in: text)
        }

        init?(_ index: Int, of rows: [NSRange], in text: NSString) {
            let line = NoteLine(rows[index], in: text), start = line.range.location
            cells = EditorSyntax.tableCells(text.substring(with: NSRange(location: start, length: line.wordsEnd - start))).cells.map {
                let cell = NSRange(location: start + $0.location, length: $0.length)
                return (cell, EditorSyntax.words(ofCell: cell, in: text))
            }
            guard !cells.isEmpty else { return nil }
            (self.rows, self.index, self.text) = (rows, index, text)
        }

        /// The end of its last words; of the header's in the dashes under it, which are out of sight.
        var end: Int? {
            index == Self.dashes ? Row(0, of: rows, in: text)?.end : cells.last.map { NSMaxRange($0.words) }
        }

        /// The words before the caret, else a step to the end of the cell before.
        func backspace(_ range: NSRange, from caret: Int) -> Edit? {
            let at = cells.lastIndex { $0.cell.location <= caret } ?? 0, (cell, words) = cells[at]
            // Past the row's last pipe.
            if caret > NSMaxRange(cell) { return stay(NSMaxRange(words)) }
            if caret > words.location { return cut(from: max(range.location, words.location), to: caret, of: cell, asked: range) }
            if at > 0 { return stay(NSMaxRange(cells[at - 1].words)) }
            if index > 0 { return stay(Row(index - 1, of: rows, in: text)?.end ?? caret) }
            // An empty line over the table goes, what holds it apart stays.
            guard let above = BlockGaps.blankLine(at: rows[0].location - 1, in: text), !BlockGaps.isBreak(above, in: text) else { return stay(caret) }
            return Edit(range: above, text: "", caret: caret - above.length)
        }

        /// The words after the caret; at their end nothing.
        func delete(_ range: NSRange, from caret: Int) -> Edit? {
            guard let (cell, words) = cells.last(where: { $0.cell.location <= caret }) ?? cells.first, caret < NSMaxRange(words) else { return stay(caret) }
            // A caret before the words is drawn at them.
            let start = max(caret, words.location), letter = NSMaxRange(text.rangeOfComposedCharacterSequence(at: start))
            return cut(from: start, to: min(max(NSMaxRange(range), letter), NSMaxRange(words)), of: cell, asked: range)
        }

        /// The words in `range` go, cell by cell, each mark with the last of its own.
        func clearing(_ range: NSRange) -> [Edit] {
            cells.compactMap { cell, words -> Edit? in
                let asked = NSIntersectionRange(range, words)
                guard asked.length > 0 else { return nil }
                guard let edit = InlinePairs(in: cell, of: text).deleting(whole(asked, of: cell), in: text) else { return nil }
                return edit.text.isEmpty ? closing(cell, without: edit.range) ?? edit : edit
            }
        }

        /// The delete of what `cell` gives of `range`, nil when it is all of it.
        private func cut(from start: Int, to end: Int, of cell: NSRange, asked range: NSRange) -> Edit? {
            let gone = whole(NSRange(location: start, length: end - start), of: cell)
            // Without a dash in each cell the line under the header makes no table.
            if index == Self.dashes, !(text.substring(with: cell) as NSString)
                .replacingCharacters(in: NSRange(location: gone.location - cell.location, length: gone.length), with: "").contains("-") { return stay(gone.location) }
            if let closed = closing(cell, without: gone) { return closed }
            return gone == range ? nil : Edit(range: gone, text: "", caret: gone.location)
        }

        /// `range` of `cell` for a delete: a pipe that is a letter goes with
        /// its backslash, and none is left that would take the cell's own pipe
        /// for a letter.
        private func whole(_ range: NSRange, of cell: NSRange) -> NSRange {
            var gone = range, at = cell.location
            while at < NSMaxRange(cell) - 1 {
                guard text.character(at: at) == 92 else { at += 1; continue }
                let pair = NSRange(location: at, length: 2)
                if text.character(at: at + 1) == 124, NSIntersectionRange(pair, gone).length > 0 { gone = NSUnionRange(gone, pair) }
                at += 2
            }
            if NSMaxRange(gone) == NSMaxRange(cell) {
                var first = gone.location
                while first > cell.location, text.character(at: first - 1) == 92 { first -= 1 }
                if !(gone.location - first).isMultiple(of: 2) { gone = NSRange(location: gone.location - 1, length: gone.length + 1) }
            }
            return gone
        }

        /// The delete of the last words in the first or the last cell of a row
        /// that has no pipe at that end: it gets one, or the cell would go too.
        private func closing(_ cell: NSRange, without gone: NSRange) -> Edit? {
            let line = NoteLine(rows[index], in: text)
            let isOpen = (start: cell.location == line.range.location, end: NSMaxRange(cell) == line.wordsEnd)
            guard isOpen.start || isOpen.end, (text.substring(with: cell) as NSString)
                .replacingCharacters(in: NSRange(location: gone.location - cell.location, length: gone.length), with: "").allSatisfy(\.isWhitespace) else { return nil }
            return Edit(range: cell, text: (isOpen.start ? "|" : "") + "  " + (isOpen.end ? "|" : ""), caret: cell.location + (isOpen.start ? 2 : 1))
        }
    }
}
