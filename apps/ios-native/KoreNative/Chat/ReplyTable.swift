import Foundation

/// A Markdown table in a reply, read for both apps: the header, the rows cut
/// or filled to its columns, and the side each column hangs from.
struct ReplyTable: Equatable {
    enum Side { case leading, center, trailing }

    var header: [String]
    var rows: [[String]]
    var sides: [Side]

    /// What stands at a line that may open a table.
    enum Reading: Equatable {
        case table(ReplyTable)
        /// The head of a table still on its way: nothing to draw yet, so its
        /// pipes never flash as words.
        case arriving
    }

    /// The table that starts at `lines[index]`, moving `index` past it; nil
    /// leaves the line to be read as text.
    static func read(_ lines: [String], at index: inout Int, streaming: Bool = false) -> Reading? {
        let head = lines[index].trimmingCharacters(in: .whitespaces)
        guard head.contains("|") else { return nil }
        let next = index + 1 < lines.count ? lines[index + 1].trimmingCharacters(in: .whitespaces) : ""
        let header = cells(head)
        guard let sides = sides(next), sides.count == header.count else {
            guard streaming, head.hasPrefix("|"), index + 2 >= lines.count, next.allSatisfy({ "|-: ".contains($0) }) else { return nil }
            index = lines.count
            return .arriving
        }
        index += 2
        var rows: [[String]] = []
        while index < lines.count, lines[index].contains("|") {
            let row = cells(lines[index].trimmingCharacters(in: .whitespaces))
            rows.append(header.indices.map { $0 < row.count ? row[$0] : "" })
            index += 1
        }
        return .table(ReplyTable(header: header, rows: rows, sides: sides))
    }

    /// The columns of `|---|:--:|---:|`, nil for any other line.
    private static func sides(_ line: String) -> [Side]? {
        guard line.contains("|"), line.contains("-") else { return nil }
        var sides: [Side] = []
        for cell in cells(line) {
            guard cell.wholeMatch(of: /:?-+:?/) != nil else { return nil }
            sides.append(!cell.hasSuffix(":") ? .leading : cell.hasPrefix(":") ? .center : .trailing)
        }
        return sides
    }

    /// The cells between the pipes. `\|` is a pipe in the text, and the one in
    /// `[[Note|label]]` belongs to the link.
    private static func cells(_ line: String) -> [String] {
        var cells: [String] = [], cell = "", inLink = false
        var rest = line[...]
        if rest.hasPrefix("|") { rest.removeFirst() }
        while let character = rest.first {
            if rest.hasPrefix("\\|") {
                cell += "|"
                rest.removeFirst(2)
                continue
            }
            if rest.hasPrefix("[[") { inLink = rest.contains("]]") } else if rest.hasPrefix("]]") { inLink = false }
            if character == "|", !inLink { cells.append(cell); cell = "" } else { cell.append(character) }
            rest.removeFirst()
        }
        // The closing pipe ends the row; it opens no column.
        if !cell.trimmingCharacters(in: .whitespaces).isEmpty || cells.isEmpty { cells.append(cell) }
        return cells.map { $0.trimmingCharacters(in: .whitespaces).replacing(/<br\s*\/?>/.ignoresCase(), with: "\n") }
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
