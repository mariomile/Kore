import Foundation

/// What can be done to a row or a column of a table, from its menus and keys.
/// The change itself is `TableText`'s.
enum TableEdit: CaseIterable {
    case rowAbove, rowBelow, rowUp, rowDown
    case sortAscending, sortDescending, columnLeft, columnRight, moveLeft, moveRight, alignLeft, alignCenter, alignRight
    case deleteRow, deleteColumn

    var title: String {
        switch self {
        case .rowAbove: "Add row above"
        case .rowBelow: "Add row below"
        case .rowUp: "Move row up"
        case .rowDown: "Move row down"
        case .sortAscending: "Sort ascending"
        case .sortDescending: "Sort descending"
        case .columnLeft: "Add column left"
        case .columnRight: "Add column right"
        case .moveLeft: "Move column left"
        case .moveRight: "Move column right"
        case .alignLeft: "Align left"
        case .alignCenter: "Align center"
        case .alignRight: "Align right"
        case .deleteRow: "Delete row"
        case .deleteColumn: "Delete column"
        }
    }

    /// Nil for how a column lines up: the words say it.
    var icon: String? {
        switch self {
        case .rowAbove, .rowBelow, .columnLeft, .columnRight: "Plus"
        case .rowUp, .sortAscending: "ArrowUp"
        case .rowDown, .sortDescending: "ArrowDown"
        case .moveLeft: "ArrowLeft"
        case .moveRight: "ArrowRight"
        case .alignLeft, .alignCenter, .alignRight: nil
        case .deleteRow, .deleteColumn: "Trash"
        }
    }

    /// Makes a cell to write in.
    var isAdd: Bool { [.rowAbove, .rowBelow, .columnLeft, .columnRight].contains(self) }
    var isDelete: Bool { self == .deleteRow || self == .deleteColumn }
    var isAlign: Bool { self == .alignLeft || self == .alignCenter || self == .alignRight }

    /// What can be done to a row (0 the header, 1 its dashes) of `table`.
    static func forRow(_ row: Int, of table: TableText) -> [TableEdit] {
        let isBody = table.bodyRows.contains(row)
        return (isBody ? [.rowAbove] : []) + [.rowBelow]
            + (isBody && row > TableText.firstBodyRow ? [.rowUp] : []) + (isBody && row < table.count - 1 ? [.rowDown] : [])
            + (isBody ? [.deleteRow] : [])
    }

    /// What can be done to a column of `table`.
    static func forColumn(_ column: Int, of table: TableText) -> [TableEdit] {
        (table.bodyRows.count > 1 ? [.sortAscending, .sortDescending] : []) + [.columnLeft, .columnRight]
            + (column > 0 ? [.moveLeft] : []) + (column < table.width - 1 ? [.moveRight] : [])
            + [.alignLeft, .alignCenter, .alignRight] + (table.width > 1 ? [.deleteColumn] : [])
    }

    /// The table's rows as cells, trimmed; nil when a row is not a table row.
    static func cells(_ table: String) -> [[String]] {
        table.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { row in
            let ns = row as NSString
            return EditorSyntax.tableCells(row).cells.map { ns.substring(with: $0).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// `table` with the command applied at `row`, `column`: what to write and
    /// where the caret goes. Nil when it does not apply.
    func apply(to table: TableText, row: Int, column: Int) -> BlockGaps.Edit? {
        var table = table
        return change(&table, row: row, column: column).flatMap { table.edit(caretIn: $0.row, $0.column) }
    }

    /// Carries the command out on `table` at `row`, `column`, and says which
    /// cell it is about then: the new one, the one that moved, the one in the
    /// place of what went. Nil when it does not apply.
    func change(_ table: inout TableText, row: Int, column: Int) -> (row: Int, column: Int)? {
        guard row < table.count else { return nil }
        let column = min(column, table.width - 1), inBody = max(TableText.firstBodyRow, row), named = row == 1 ? 0 : row
        switch self {
        case .rowAbove:
            table.addRow(at: inBody)
            return (inBody, column)
        case .rowBelow:
            table.addRow(at: max(TableText.firstBodyRow, row + 1))
            return (max(TableText.firstBodyRow, row + 1), column)
        case .rowUp, .rowDown:
            let target = row + (self == .rowUp ? -1 : 1)
            table.moveRow(row, to: target)
            return (target, column)
        case .columnLeft, .columnRight:
            let at = self == .columnLeft ? column : column + 1
            table.addColumn(at: at)
            return (named, at)
        case .moveLeft, .moveRight:
            let target = column + (self == .moveLeft ? -1 : 1)
            table.moveColumn(column, to: target)
            return (named, target)
        case .sortAscending, .sortDescending:
            table.sort(by: column, ascending: self == .sortAscending)
            return (0, column)
        case .alignLeft, .alignCenter, .alignRight:
            table.align(column, to: self == .alignLeft ? .leading : self == .alignCenter ? .center : .trailing)
            return (named, column)
        case .deleteRow:
            guard table.bodyRows.contains(row) else { return nil }
            table.removeRow(row)
            // The row that took its place, the one above at the end, the header with none left.
            return (table.bodyRows.isEmpty ? 0 : min(row, table.count - 1), column)
        case .deleteColumn:
            guard table.width > 1 else { return nil }
            table.removeColumn(column)
            return (named, min(column, table.width - 1))
        }
    }
}
