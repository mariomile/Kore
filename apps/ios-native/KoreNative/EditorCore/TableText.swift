import Foundation

/// A Markdown table taken apart to be changed by hand: rows and columns added,
/// taken out, moved, sorted and lined up. Every cell keeps the text it was
/// written with, its spaces included, and a line nothing changed stays as it is.
///
/// Rows count as they are written: 0 is the header, 1 its dashes.
struct TableText {
    private struct Row {
        /// The spaces before its first pipe.
        var lead: String
        /// What is written from pipe to pipe.
        var cells: [String]
        /// Whether it has its outer pipes.
        var opens: Bool
        var closes: Bool
        /// What follows its last pipe.
        var tail: String
        /// The row it was before the changes; nil for a new one.
        var was: Int?

        var written: String { lead + (opens ? "|" : "") + cells.joined(separator: "|") + (closes ? "|" : "") + tail }

        /// The outer pipes, without which an empty cell at an edge is none, and
        /// `count` cells at least.
        mutating func complete(to count: Int, dashes: Bool) {
            if !opens, let first = cells.first {
                cells[0] = first.first?.isWhitespace == true ? first : " " + first
                opens = true
            }
            if !closes, let last = cells.last {
                // A space also keeps a backslash at its end off the new pipe.
                cells[cells.count - 1] = last.last?.isWhitespace == true ? last : last + " "
                closes = true
            }
            while cells.count < count { cells.append(dashes ? TableText.dashes : TableText.empty) }
        }
    }

    static let firstBodyRow = 2
    private static let empty = "  "
    private static let dashes = " --- "

    /// The table's place in its text, from its first line to its last one's end.
    private let block: NSRange
    private let old: [unichar]
    /// What stands between two lines, and after the last one.
    private let newline: String
    private let end: String
    /// The id of the block, on whatever row is the last one.
    private let id: String
    private var rows: [Row]
    /// The column each one was before the changes; nil for a new one.
    private var columns: [Int?]

    /// The table on the line at `place`; nil when there is none.
    init?(at place: Int, in text: NSString) {
        guard let table = EditorSyntax.table(text, BlockModel.line(at: place, in: text)), table.rows.count >= Self.firstBodyRow else { return nil }
        let lines = table.rows.map { row in
            var line = text.substring(with: row)
            while let last = line.last, last.isNewline { line.removeLast() }
            return line
        }
        let ends = zip(table.rows, lines).map { text.substring(with: $0).dropFirst($1.count) }
        block = table.block
        old = Array(text.substring(with: table.block).utf16)
        newline = String(ends.first { !$0.isEmpty } ?? "\n")
        end = String(ends.last ?? "")
        let id = lines.last.flatMap { line in BlockIds.tail(of: line).map { (line as NSString).substring(with: $0) } } ?? ""
        self.id = id
        rows = lines.enumerated().map { index, line in
            var row = Self.row(index == lines.count - 1 && !id.isEmpty ? String(line.dropLast(id.count)) : line)
            row.was = index
            return row
        }
        columns = Array(0..<(rows.map(\.cells.count).max() ?? 0))
        guard rows.allSatisfy({ !$0.cells.isEmpty }) else { return nil }
    }

    private static func row(_ line: String) -> Row {
        let text = line as NSString, (cells, pipes) = EditorSyntax.tableCells(line)
        guard let first = cells.first, let last = cells.last else { return Row(lead: "", cells: [], opens: false, closes: false, tail: "") }
        let opens = pipes.first.map { $0 < first.location } ?? false, closes = pipes.last.map { $0 >= NSMaxRange(last) } ?? false
        return Row(lead: opens ? text.substring(to: first.location - 1) : "", cells: cells.map(text.substring), opens: opens, closes: closes,
                   tail: closes ? text.substring(from: NSMaxRange(last) + 1) : "")
    }

    // MARK: What it holds

    /// Its columns, of the row that has the most.
    var width: Int { rows.map(\.cells.count).max() ?? 0 }
    /// Its rows, the header and the dashes too.
    var count: Int { rows.count }
    var bodyRows: Range<Int> { Self.firstBodyRow..<max(Self.firstBodyRow, rows.count) }

    /// What a cell says, without its spaces; nothing past the end of a short row.
    func words(row: Int, column: Int) -> String {
        guard rows.indices.contains(row), rows[row].cells.indices.contains(column) else { return "" }
        return rows[row].cells[column].trimmingCharacters(in: .whitespaces)
    }

    func isEmpty(row: Int) -> Bool { (0..<width).allSatisfy { words(row: row, column: $0).isEmpty } }

    /// Whether nothing is written in `column`; a header Kore gave it is
    /// nothing, wherever the column has moved to since.
    func isEmpty(column: Int) -> Bool {
        bodyRows.allSatisfy { words(row: $0, column: column).isEmpty } && (words(row: 0, column: column).isEmpty || words(row: 0, column: column).wholeMatch(of: #/Column \d+/#) != nil)
    }

    /// What a new column is called until it gets a name.
    private static func title(of column: Int) -> String { "Column \(column + 1)" }

    /// Where the cell once at `row`, `column` is now; nil when it is gone.
    func place(ofOld row: Int, _ column: Int) -> (row: Int, column: Int)? {
        guard let row = rows.firstIndex(where: { $0.was == row }), let column = columns.firstIndex(of: column) else { return nil }
        return (row, column)
    }

    // MARK: Changes

    /// A new empty row at `index`, under the dashes at the highest.
    mutating func addRow(at index: Int) {
        rows.insert(Row(lead: rows[0].lead, cells: Array(repeating: Self.empty, count: width), opens: true, closes: true, tail: ""),
                    at: min(max(Self.firstBodyRow, index), rows.count))
    }

    /// A new column at `index`, with a name to write over.
    mutating func addColumn(at index: Int) {
        let width = width, at = min(max(0, index), width)
        for row in rows.indices {
            rows[row].complete(to: at, dashes: row == 1)
            rows[row].cells.insert(row == 0 ? " \(Self.title(of: width)) " : row == 1 ? Self.dashes : Self.empty, at: at)
        }
        columns.insert(nil, at: at)
    }

    /// Takes a row of the body out. The only one of a table with an id is
    /// emptied: with the id after its dashes it would be no table.
    mutating func removeRow(_ index: Int) {
        guard bodyRows.contains(index) else { return }
        if bodyRows.count == 1, !id.isEmpty { return empty(rows: index...index, columns: 0...width) }
        rows.remove(at: index)
    }

    /// Takes a column out, unless it is the only one.
    mutating func removeColumn(_ index: Int) {
        guard width > 1 else { return }
        for row in rows.indices where rows[row].cells.indices.contains(index) {
            rows[row].complete(to: 0, dashes: row == 1)
            rows[row].cells.remove(at: index)
            if rows[row].cells.isEmpty { rows[row].cells = [row == 1 ? Self.dashes : Self.empty] }
        }
        if columns.indices.contains(index) { columns.remove(at: index) }
    }

    /// Moves a row of the body to be the one at `target`.
    mutating func moveRow(_ index: Int, to target: Int) {
        guard bodyRows.contains(index), bodyRows.contains(target) else { return }
        rows.insert(rows.remove(at: index), at: target)
    }

    /// Moves a column to be the one at `target`, its side with it.
    mutating func moveColumn(_ index: Int, to target: Int) {
        guard index != target, (0..<width).contains(index), (0..<width).contains(target) else { return }
        for row in rows.indices {
            rows[row].complete(to: max(index, target) + 1, dashes: row == 1)
            rows[row].cells.insert(rows[row].cells.remove(at: index), at: target)
        }
        columns.insert(columns.remove(at: index), at: target)
    }

    /// Grown or shrunk at its end to `width` columns and `height` rows of body,
    /// one of each at least: what has words in it stays.
    mutating func resize(to width: Int, by height: Int) {
        while self.width < width { addColumn(at: self.width) }
        while self.width > max(1, width), isEmpty(column: self.width - 1) { removeColumn(self.width - 1) }
        while bodyRows.count < height { addRow(at: count) }
        while bodyRows.count > max(1, height), isEmpty(row: count - 1) { removeRow(count - 1) }
    }

    /// Lines the words of a column up on `side`.
    mutating func align(_ column: Int, to side: EditorSyntax.ColumnSide) {
        guard (0..<width).contains(column) else { return }
        rows[1].complete(to: column + 1, dashes: true)
        let cell = rows[1].cells[column], written = cell.trimmingCharacters(in: .whitespaces)
        let isAlready = switch side {
        case .leading: !written.hasSuffix(":")
        case .center: written.hasPrefix(":") && written.hasSuffix(":")
        case .trailing: !written.hasPrefix(":") && written.hasSuffix(":")
        }
        guard !isAlready else { return }
        let count = max(3, cell.count { $0 == "-" })
        let dashes = String(repeating: "-", count: count)
        let marks = switch side {
        case .leading: dashes
        case .center: ":" + dashes + ":"
        case .trailing: dashes + ":"
        }
        rows[1].cells[column] = String(cell.prefix { $0.isWhitespace }) + marks + String(cell.reversed().prefix { $0.isWhitespace })
    }

    /// Puts the body's rows in the order of what `column` says (`TableOrder`).
    mutating func sort(by column: Int, ascending: Bool) {
        let body = Array(rows[bodyRows]), order = TableOrder(bodyRows.map { words(row: $0, column: column) })
        rows.replaceSubrange(bodyRows, with: order.sorted(ascending: ascending).map { body[$0] })
    }

    /// Empties the cells of `rows` and `columns`; the dashes stay.
    mutating func empty(rows cleared: ClosedRange<Int>, columns: ClosedRange<Int>) {
        for row in cleared where row != 1 && rows.indices.contains(row) {
            for column in columns where rows[row].cells.indices.contains(column) && !words(row: row, column: column).isEmpty {
                rows[row].complete(to: 0, dashes: false)
                rows[row].cells[column] = Self.empty
            }
        }
    }

    // MARK: Written back

    private var lines: [String] { rows.enumerated().map { $1.written + ($0 == rows.count - 1 ? id : "") } }

    /// What to write for the changes made, over the lines they touched alone,
    /// with the caret in the cell at `row`, `column`. Nil when nothing changed.
    func edit(caretIn row: Int, _ column: Int) -> BlockGaps.Edit? {
        let lines = lines, new = Array((lines.joined(separator: newline) + end).utf16)
        guard new != old else { return nil }
        var start = zip(old, new).prefix { $0 == $1 }.count
        while start > 0, old[start - 1] != 10 { start -= 1 }
        var under = zip(old[start...].reversed(), new[start...].reversed()).prefix { $0 == $1 }.count
        while under > 0, old[old.count - under - 1] != 10 || new[new.count - under - 1] != 10 { under -= 1 }
        return BlockGaps.Edit(range: NSRange(location: block.location + start, length: old.count - under - start),
                              text: String(decoding: new[start..<(new.count - under)], as: UTF16.self),
                              caret: caret(in: row, column))
    }

    /// Where the words of a cell start in the note, once the changes are written.
    func caret(in row: Int, _ column: Int) -> Int { block.location + place(row: row, column: column, in: lines) }

    /// Where the words of a cell start, from the start of the table.
    private func place(row: Int, column: Int, in lines: [String]) -> Int {
        let row = min(max(0, row), lines.count - 1), above = lines.prefix(row).reduce(0) { $0 + $1.utf16.count + newline.utf16.count }
        let line = lines[row] as NSString, cells = EditorSyntax.tableCells(line as String).cells
        guard !cells.isEmpty else { return above }
        return above + EditorSyntax.words(ofCell: cells[min(max(0, column), cells.count - 1)], in: line).location
    }
}
