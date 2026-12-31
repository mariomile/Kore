import Foundation
@testable import Kore_Native

/// Tables as people and agents write them, and what is wrong in how a page
/// shows one. Both apps' tests draw each of them (`TableCorpusTests`). What
/// is right is read off the drawing alone, never off the code that drew it.
struct TableSample {
    enum Side { case leading, center, trailing }

    var name: String
    /// The header, then the rows; an empty cell shows nothing.
    var cells: [[String]]
    var sides: [Side] = []
    /// Written with a pipe at each end of its rows.
    var isClosed = true

    /// The table between two lines of words.
    var note: String {
        "Over it.\n\n" + lines.joined(separator: "\n") + "\n\nUnder it.\n"
    }

    private var lines: [String] {
        let dashes = cells[0].indices.map { column -> String in
            switch side(column) {
            case .leading: "---"
            case .center: ":---:"
            case .trailing: "---:"
            }
        }
        return ([cells[0], dashes] + cells.dropFirst()).map { row in
            let row = row.joined(separator: " | ")
            return isClosed ? "| \(row) |" : row
        }
    }

    private func side(_ column: Int) -> Side { column < sides.count ? sides[column] : .leading }

    // MARK: The samples

    private static let long = "for a plain sentence that goes on for much longer than a phone is wide, so it wraps"

    static let written: [TableSample] = [
        TableSample(name: "small", cells: [["Bed", "Plant"], ["1", "Mint"], ["2", "Sage"]]),
        TableSample(name: "wide", cells: [["Tool", "Use it when"], ["rake", long], ["hoe", ""]]),
        TableSample(name: "no outer pipes", cells: [["Bed", "Plant", "Water"], ["1", "Mint", "daily"], ["2", "Sage", "weekly"]], isClosed: false),
        TableSample(name: "no outer pipes, wide", cells: [["Tool", "Use it when"], ["rake", long], ["hoe", "it rains"]], isClosed: false),
        TableSample(name: "links with a name", cells: [["Plant", "Bed"], ["[[Roses|the roses]]", "north"], [#"[[Mint\|the mint]]"#, "south"]]),
        TableSample(name: "links with a name, wide", cells: [["Plant", "Why"], ["[[Roses|the roses]]", long], [#"[[Mint\|the mint]]"#, "it grows"]]),
        TableSample(name: "sides", cells: [["Plant", "Seen", "Cost"], ["Mint", "yes", "4.50"], ["Sage", "no", "12.00"]], sides: [.leading, .center, .trailing]),
        TableSample(name: "sides, wide", cells: [["Plant", "Cost", "Why"], ["Mint", "4.50", long], ["Sage", "12.00", "short"]], sides: [.leading, .trailing, .leading]),
        TableSample(name: "sides, no outer pipes", cells: [["Cost", "Plant"], ["4.50", "Mint"], ["12.00", "Sage"]], sides: [.trailing, .center], isClosed: false),
        TableSample(name: "breaks", cells: [["Bed", "Plants"], ["1", "mint<br>sage<br/>thyme"], ["2", "roses"]]),
        TableSample(name: "breaks, wide", cells: [["Bed", "Plants"], ["1", "mint<br>" + long], ["2", "roses"]]),
        TableSample(name: "marks", cells: [["**Bed**", "`code`"], ["**1**", "a **bold** word"], ["~~2~~", #"red \| white"#]]),
        TableSample(name: "code beside words", cells: [["Tool", "Kind", "No."], ["`watering_can`", "`iron` and `wood`", "1"], ["rake", "*old*", "2"], ["**`hoe`**", "==new==", "3"]], sides: [.leading, .trailing, .center]),
        TableSample(name: "code, wide", cells: [["Tool", "Why"], ["the `watering_can_lid` too", long], ["rake", "short"]]),
        TableSample(name: "a total in bold", cells: [["Plant", "Cost"], ["Mint", "4.50"], ["**Total**", "**12.00**"]], sides: [.leading, .trailing]),
        TableSample(name: "tags first", cells: [["Tag", "Use"], ["#garden", "beds"], ["#house", "pots"]], isClosed: false),
        TableSample(name: "more columns than the page", cells: [["Plant", "January", "February", "March", "April", "May", "June", "Whole year"], ["Mint", "120.50", "98.00", "131.25", "99.10", "87.40", "102.75", "639.00"], ["**Everything**", "**1,120.50**", "**998.00**", "**1,131.25**", "**999.10**", "**987.40**", "**1,102.75**", "**6,339.00**"]], sides: [.leading] + Array(repeating: .trailing, count: 7)),
        TableSample(name: "more columns, words and links", cells: [["Tool", "Where", "Who has it", "Needs", "Bought", "Notes"], ["rake", "the shed", "[[Roses|the roses]]", "sharpening", "2021", long], ["hoe", "", "nobody", "`nothing`", "2019", "by the<br>gate"]]),
        TableSample(name: "more columns, no outer pipes", cells: [["Bed", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], ["1", "watering", "weeding", "watering", "planting", "watering", "resting"]], isClosed: false),
        TableSample(name: "one column", cells: [["Bed"], ["1"], ["2"]]),
        TableSample(name: "empty header", cells: [["", ""], ["Mint", "daily"]]),
        TableSample(name: "other letters", cells: [["Größe", "Ελλάδα"], ["città", "Москва"], ["日本", "🌱 seeds"]]),
    ]

    /// `count` more, the same ones for the same `seed`.
    static func made(_ count: Int, seed: UInt64, columns: ClosedRange<Int> = 1...4) -> [TableSample] {
        var random = Seeded(state: seed)
        let words = ["mint", "sage", "roses", "the", "wall", "water", "daily", "a", "12.00", "tomatoes", "deep", "pot", "**tired**", "`weeds`", "[[Roses|bed]]", "in"]
        return (0..<count).map { number in
            let columns = Int.random(in: columns, using: &random), rows = Int.random(in: 2...7, using: &random)
            let most = [2, 5, 18].randomElement(using: &random)!
            let isClosed = columns == 1 || Bool.random(using: &random)
            let cells = (0..<rows).map { row in
                (0..<columns).map { column -> String in
                    // A row without outer pipes needs words at its ends to have them all.
                    let least = isClosed && row > 0 ? 0 : 1
                    let said = (0..<Int.random(in: least...most, using: &random)).map { _ in words.randomElement(using: &random)! }
                    return said.joined(separator: Int.random(in: 0..<6, using: &random) == 0 ? "<br>" : " ")
                }
            }
            let sides = (0..<columns).map { _ in [Side.leading, .leading, .center, .trailing].randomElement(using: &random)! }
            return TableSample(name: "made \(number) of seed \(seed)", cells: cells, sides: sides, isClosed: isClosed)
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    // MARK: What is wrong

    /// The faults a reader would see in the table as it is drawn on a page
    /// `width` wide, or as wide as the table once it scrolls: `isHidden` tells of a character, `lines` where words
    /// stand, a frame for each line they take, from the page's left edge.
    func faults(width: CGFloat, isHidden: (Int) -> Bool, lines: (NSRange) -> [CGRect]) -> [String] {
        let text = note as NSString
        var faults: [String] = [], frames: [[[CGRect]]] = []
        for (row, range) in ranges(in: text).enumerated() {
            for pipe in pipes(beside: range.cells, in: text, of: range.line) where !isHidden(pipe) { faults.append("row \(row) shows a pipe at \(pipe)") }
            frames.append(range.cells.map { $0.length > 0 ? lines($0) : [] })
            for (column, cell) in range.cells.enumerated() where cell.length > 0 {
                if frames[row][column].isEmpty { faults.append("row \(row) column \(column) has no words in sight") }
                let least = EditorSyntax.breaks(in: Array(text.substring(with: cell).utf16)[...]).count + 1
                if frames[row][column].count < least { faults.append("row \(row) column \(column) shows \(frames[row][column].count) of its \(least) lines") }
                faults += broken(cell, in: text, lines).map { "row \(row) breaks the word \($0)" }
            }
        }
        for (row, next) in zip(frames, frames.dropFirst()).enumerated() {
            let foot = next.0.joined().map(\.maxY).max(), top = next.1.joined().map(\.minY).min()
            if let foot, let top, foot > top + 1 { faults.append("row \(row) runs \(foot - top) pt into the one under it") }
        }
        for column in cells[0].indices {
            let own = frames.flatMap { $0[column] }
            guard let left = own.map(\.minX).min(), let right = own.map(\.maxX).max() else { continue }
            if left < 0 || right > width + 1 { faults.append("column \(column) leaves the page: \(left) to \(right) of \(width)") }
            if column + 1 < cells[0].count, let next = frames.flatMap({ $0[column + 1] }).map(\.minX).min(), right > next + 1 { faults.append("column \(column) runs into the next: \(right) past \(next)") }
            let hangs = own.map { frame -> CGFloat in
                switch side(column) {
                case .leading: frame.minX
                case .center: frame.midX
                case .trailing: frame.maxX
                }
            }
            if let least = hangs.min(), let most = hangs.max(), most - least > 2.5 { faults.append("column \(column) is not in line: \(least) to \(most)") }
        }
        return faults
    }

    /// Each row but the dashes: its line and its cells, found by what was written in them.
    private func ranges(in text: NSString) -> [(line: NSRange, cells: [NSRange])] {
        let written = lines
        var at = text.range(of: "\n\n").location + 2
        return written.indices.compactMap { index in
            let line = NSRange(location: at, length: (written[index] as NSString).length)
            at = NSMaxRange(line) + 1
            guard index != 1 else { return nil }
            var from = line.location + (isClosed ? 2 : 0)
            return (line, cells[index == 0 ? 0 : index - 1].map { cell in
                let range = NSRange(location: from, length: (cell as NSString).length)
                from = NSMaxRange(range) + 3
                return range
            })
        }
    }

    /// The pipes between the cells and at the ends of the row.
    private func pipes(beside cells: [NSRange], in text: NSString, of line: NSRange) -> [Int] {
        cells.dropLast().map { NSMaxRange($0) + 1 } + (isClosed ? [line.location, NSMaxRange(line) - 1] : [])
    }

    /// The words of `cell` that start on one line and end on another.
    private func broken(_ cell: NSRange, in text: NSString, _ lines: (NSRange) -> [CGRect]) -> [String] {
        var words: [(word: String, range: NSRange)] = []
        text.enumerateSubstrings(in: cell, options: .byWords) { word, range, _, _ in
            if let word, word != "br" { words.append((word, range)) }
        }
        return words.filter { lines($0.range).count > 1 }.map(\.word)
    }
}
