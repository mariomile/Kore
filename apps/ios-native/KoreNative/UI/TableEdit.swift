import Foundation

/// Row and column commands on a GFM table (the table handle's Insert and
/// Delete in Kore's editor): the table's text rewritten, one row per line,
/// cells kept as written, and where the caret goes.
enum TableEdit: CaseIterable {
    case rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn

    var title: String {
        switch self {
        case .rowAbove: "Add row above"
        case .rowBelow: "Add row below"
        case .columnLeft: "Add column left"
        case .columnRight: "Add column right"
        case .deleteRow: "Delete row"
        case .deleteColumn: "Delete column"
        }
    }

    var icon: String {
        switch self {
        case .rowAbove, .rowBelow, .columnLeft, .columnRight: "Plus"
        case .deleteRow, .deleteColumn: "Trash"
        }
    }

    /// The commands that make sense on `row` (0 header, 1 separator) of a
    /// table with `columns` columns.
    static func available(row: Int, columns: Int) -> [TableEdit] {
        var out: [TableEdit] = []
        if row >= 2 { out.append(.rowAbove) }
        out += [.rowBelow, .columnLeft, .columnRight]
        if row >= 2 { out.append(.deleteRow) }
        if columns > 1 { out.append(.deleteColumn) }
        return out
    }

    /// The table's rows as cells, trimmed; nil when a row is not a table row.
    static func cells(_ table: String) -> [[String]] {
        table.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { row in
            let ns = row as NSString
            return EditorSyntax.tableCells(row).cells.map { ns.substring(with: $0).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// The column the caret at `offset` of `row` (a row's own text) sits in.
    static func column(in row: String, at offset: Int) -> Int {
        let pipes = EditorSyntax.tableCells(row).pipes
        let before = pipes.filter { $0 < offset }.count
        // No leading pipe: the first cell starts the row.
        let leading = row.trimmingCharacters(in: .whitespaces).hasPrefix("|")
        return max(0, leading ? before - 1 : before)
    }

    /// `table` with the command applied at `row`, `column`; the new text and
    /// the offset, in it, of the cell the caret lands in. Nil when it does
    /// not apply.
    func apply(to table: String, row: Int, column: Int) -> (text: String, caret: Int)? {
        var rows = Self.cells(table)
        guard rows.count >= 2, row < rows.count else { return nil }
        let width = rows.map(\.count).max() ?? 0
        rows = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
        let col = min(column, width - 1)
        var target = (row: row, column: col)
        switch self {
        case .rowAbove, .rowBelow:
            let at = self == .rowAbove ? max(2, row) : max(2, row + 1)
            rows.insert(Array(repeating: "", count: width), at: at)
            target = (at, col)
        case .deleteRow:
            guard row >= 2 else { return nil }
            rows.remove(at: row)
            // The row that took its place, the one above at the end, the header with none left.
            target = (rows.count > 2 ? min(row, rows.count - 1) : 0, col)
        case .columnLeft, .columnRight:
            let at = self == .columnLeft ? col : col + 1
            for i in rows.indices { rows[i].insert(i == 1 ? "---" : "", at: at) }
            target = (row == 1 ? 0 : row, at)
        case .deleteColumn:
            guard width > 1 else { return nil }
            for i in rows.indices { rows[i].remove(at: col) }
            target = (row == 1 ? 0 : row, min(col, width - 2))
        }
        let lines = rows.map { "| " + $0.map { $0.isEmpty ? " " : $0 }.joined(separator: " | ") + " |" }
        let text = lines.joined(separator: "\n") + (table.hasSuffix("\n") ? "\n" : "")
        // The caret: after "| " and the cells before it, in the target row.
        var caret = lines.prefix(target.row).reduce(0) { $0 + ($1 as NSString).length + 1 }
        let cells = rows[target.row]
        caret += 2 + cells.prefix(target.column).reduce(0) { $0 + (($1.isEmpty ? " " : $1) as NSString).length + 3 }
        return (text, caret)
    }
}
