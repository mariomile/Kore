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
            guard streaming, head.hasPrefix("|") || !next.isEmpty, index + 2 >= lines.count, next.allSatisfy({ "|-: ".contains($0) }) else { return nil }
            index = lines.count
            return .arriving
        }
        index += 2
        var rows: [[String]] = []
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            // A row looks like its header; a list item naming `[[Note|label]]` is no row.
            guard head.hasPrefix("|") ? line.hasPrefix("|") : isBareRow(line) else { break }
            let arriving = streaming && index == lines.count - 1
            var row = cells(line, arriving: arriving)
            if arriving, let last = row.popLast() { row.append(ReplyEmbed.settled(last)) }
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

    /// A row of a table written without outer pipes.
    private static func isBareRow(_ line: String) -> Bool {
        line.contains("|") && line.prefixMatch(of: /#{1,6}\s|[-*+>]\s|\d+[.)]\s|```/) == nil
    }

    /// The cells between the pipes. `\|` is a pipe in the text, and the one in
    /// `[[Note|label]]` belongs to the link, also while the link is `arriving`.
    private static func cells(_ line: String, arriving: Bool = false) -> [String] {
        var cells: [String] = [], cell = "", inLink = false
        for index in line.indices {
            let character = line[index]
            guard character == "|" else {
                cell.append(character)
                if character == "[", cell.hasSuffix("[[") { inLink = arriving || line[index...].contains("]]") }
                if character == "]", cell.hasSuffix("]]") { inLink = false }
                continue
            }
            if cell.last == "\\" {
                cell.removeLast()
                cell.append("|")
            } else if inLink {
                cell.append("|")
            } else if index > line.startIndex {
                cells.append(cell)
                cell = ""
            }
        }
        // The closing pipe ends the row; it opens no column.
        if !cell.trimmingCharacters(in: .whitespaces).isEmpty || cells.isEmpty { cells.append(cell) }
        return cells.map { text in
            let text = text.trimmingCharacters(in: .whitespaces)
            return text.contains("<") ? text.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n") : text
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
