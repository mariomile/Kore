import Foundation

/// A Markdown table in a reply, read as a note's for both apps: the header, the rows cut
/// or filled to its columns, and the side each column hangs from.
struct ReplyTable: Equatable {
    typealias Side = EditorSyntax.ColumnSide

    var header: [String]
    var rows: [[String]]
    var sides: [Side]

    /// The table that starts at `lines[index]`, moving `index` past it; nil
    /// leaves the line to be read as text.
    static func read(_ lines: [String], at index: inout Int) -> ReplyTable? {
        guard let table = EditorSyntax.table(in: lines, at: index) else { return nil }
        let header = cells(table.rows[0])
        guard table.sides.count == header.count else { return nil }
        index += table.rows.count
        let rows = table.rows.dropFirst(2).map { row in
            let row = cells(row)
            return header.indices.map { $0 < row.count ? row[$0] : "" }
        }
        return ReplyTable(header: header, rows: rows, sides: table.sides)
    }

    /// The Markdown of each cell, a `\|` as the pipe it is and a `<br>` as its new line.
    private static func cells(_ row: String) -> [String] {
        EditorSyntax.tableCells(row).cells.map { cell in
            var letters = Array(row.utf16)[Range(cell)!]
            for found in EditorSyntax.breaks(in: letters).reversed() { letters.replaceSubrange(found, with: [10]) }
            return String(decoding: letters, as: UTF16.self).replacingOccurrences(of: "\\|", with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    /// Column widths in `room`: each as wide as its words while they all fit;
    /// else the widest give way together, their words wrapping, down to
    /// `least`. Past that the table is wider than the room, and scrolls.
    static func widths(natural: [Double], room: Double, least: Double) -> [Double] {
        guard natural.reduce(0, +) > room else { return natural }
        var left = room, cap = least
        let sorted = natural.sorted()
        for (index, width) in sorted.enumerated() {
            let share = left / Double(sorted.count - index)
            if width > share { cap = max(least, share); break }
            left -= width
        }
        return natural.map { min($0, cap) }
    }
}
