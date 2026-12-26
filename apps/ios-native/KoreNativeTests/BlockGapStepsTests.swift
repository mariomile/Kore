import XCTest
@testable import Kore_Native

/// The screen holds still under the caret: two Returns make
/// an empty line, and a letter typed there stays where the caret stood.
final class BlockGapStepsTests: XCTestCase {
    /// The recorded case: a list, out of it, Return, one letter.
    func testALetterAfterTwoReturnsStaysWhereTheCaretWas() {
        for leavesWithReturn in [true, false] {
            var page = GapPage("- a\n- |")
            if leavesWithReturn { page.ret() } else { page.backspace() }
            page.ret()
            let row = page.row
            page.type("M")
            XCTAssertEqual(page.row, row, "the letter stands where the caret stood: \(page.marked.debugDescription)")
            page.backspace()
            XCTAssertEqual(page.row, row, "and deleting it leaves the caret there: \(page.marked.debugDescription)")
        }
    }

    /// Words typed right above a block stay a paragraph of their own in any
    /// Markdown app: a break goes under them where the next line would join
    /// them, or, a row of dashes, make a heading of them. Deleted, they leave
    /// the note as it was.
    func testWordsTypedAboveABlockStayApartFromIt() {
        let joins = ["words", "2. two", "---", "===", "![a](b.png)", "| a | b |\n| - | - |", "-"]
        let startsItsOwn = ["- item", "\t- item", "- [ ] task", "1. one", "> quote", "# title", "```\ncode\n```", "***"]
        for (blocks, newline) in [(joins, "\n\n"), (startsItsOwn, "\n")] {
            for block in blocks {
                var page = GapPage("a|\n\n\(block)\n")
                page.ret()
                let empty = page.marked, row = page.row, rows = page.rows
                page.type("M")
                XCTAssertEqual(page.marked, "a\n\nM|\(newline)\(block)\n")
                XCTAssertEqual([page.row, page.rows], [row, rows], "nothing moves: \(page.marked.debugDescription)")
                page.backspace()
                XCTAssertEqual(page.marked, empty)
            }
        }
    }

    /// A code block opened right above other lines starts with them, not with
    /// the break its first mark got while it was still words. Taken back one
    /// mark at a time, or typed again, the note is the same.
    func testAFenceTypedAboveABlockTakesNoBreakIntoTheCode() {
        for mark in ["`", "~"] {
            for note in ["|\nafter", "|\n\nafter", "a\n\n|\nafter", "|\n- item", "|\n", "|", "|\n\n", "- a\n\n|\n---\n", "|\n```\ncode\n```"] {
                var page = GapPage(note)
                let row = page.row
                var typed = [page.marked]
                for _ in 0..<3 { page.type(mark); typed.append(page.marked) }
                XCTAssertEqual(page.marked, note.replacingOccurrences(of: "|", with: String(repeating: mark, count: 3) + "|"), "the lines under it are the code")
                XCTAssertEqual(page.row, row)
                for before in typed.dropLast().reversed() {
                    page.backspace()
                    XCTAssertEqual(page.marked, before, "one \(mark) less, from \(note.debugDescription)")
                }
                page.type(String(repeating: mark, count: 3))
                XCTAssertEqual(page.marked, typed[3], "typed as one")
            }
        }
        var closed = GapPage("```\ncode\n``|\nafter")
        closed.type("`")
        XCTAssertEqual(closed.marked, "```\ncode\n```|\nafter")
        closed.backspace()
        XCTAssertEqual(closed.marked, "```\ncode\n``|\nafter", "a closing fence has no break to give back")
    }

    /// Random keys on small notes: Return is one line down, Backspace on an
    /// empty line one up, a letter typed or deleted moves nothing, and an
    /// empty line does not vanish when the caret leaves it.
    func testNoKeyMovesTheLinesAroundTheCaret() {
        var random = SeededKeys(seed: 20_261_223)
        for round in 0..<4_000 {
            let blocks = ["a", "- a", "# a", "> a", "a b"]
            let note = (0..<Int.random(in: 1...4, using: &random)).map { _ in
                blocks.randomElement(using: &random)! + String(repeating: "\n", count: Int.random(in: 1...4, using: &random))
            }.joined()
            var page = GapPage(note + (Bool.random(using: &random) ? "|" : "end|"))
            page.caret = page.places.randomElement(using: &random)!
            var steps = [page.marked]
            for _ in 0..<12 {
                let before = page, empty = page.lineIsEmpty
                var down = 0, key = "a letter"
                switch Int.random(in: 0..<10, using: &random) {
                case 0..<3: page.type("M")
                case 3..<6: down = page.itemIsEmpty ? 0 : 1; page.ret(); key = "Return"
                case 6..<9:
                    guard page.canBackspace else { continue }
                    page.backspace(); key = "Backspace"
                    down = empty || before.atLineStart ? -1 : 0
                default: page.caret = page.places.randomElement(using: &random)!; steps.append(page.marked); continue
                }
                steps.append(page.marked)
                let story = "round \(round), \(key): \(steps.map(\.debugDescription).joined(separator: " > "))"
                XCTAssertEqual(page.row, before.row + down, "the caret's line, \(story)")
                XCTAssertEqual(page.rows, before.rows + down, "the lines under it, \(story)")
                XCTAssertFalse(page.vanishesOnceTheCaretLeaves, "the caret's empty line, \(story)")
                if page.row != before.row + down || page.rows != before.rows + down { return }
            }
        }
    }
}

/// The same keys every run.
struct SeededKeys: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// A note as `BlockGaps` draws it and as the editors' keys change it, without
/// a screen: a line is one row, a block break none unless the caret is on it.
struct GapPage {
    var text: NSString
    var caret: Int

    init(_ marked: String) {
        let at = (marked as NSString).range(of: "|")
        text = (marked as NSString).replacingCharacters(in: at, with: "") as NSString
        caret = at.location
    }

    var marked: String { text.replacingCharacters(in: NSRange(location: caret, length: 0), with: "|") }

    private var line: NSRange { text.lineRange(for: NSRange(location: caret, length: 0)) }
    var lineIsEmpty: Bool { BlockGaps.isBlank(text, line) }
    var atLineStart: Bool { caret == line.location }
    /// Not at the note's start, nor joining a block to the words above it,
    /// where the lines around are the block's business.
    var canBackspace: Bool { caret > 0 && (!atLineStart || lineIsEmpty || !text.substring(with: line).hasPrefix("#")) }

    private var lines: [NSRange] {
        var lines: [NSRange] = [], at = 0
        while at < text.length { let line = text.lineRange(for: NSRange(location: at, length: 0)); lines.append(line); at = NSMaxRange(line) }
        if text.length == 0 || text.character(at: text.length - 1) == 10 { lines.append(NSRange(location: text.length, length: 0)) }
        return lines
    }

    private func isBreak(_ line: NSRange) -> Bool { BlockGaps.isBlank(text, line) && BlockGaps.isBreak(line, in: text) }
    private func shows(_ line: NSRange) -> Bool { line == self.line || !isBreak(line) }

    /// The rows drawn above the caret's line, and in the whole note.
    var row: Int { lines.filter { $0.location < line.location && shows($0) }.count }
    var rows: Int { lines.filter(shows).count }
    /// The caret's line is a break with a block or an empty line under it.
    var vanishesOnceTheCaretLeaves: Bool { isBreak(line) && NSMaxRange(line) < text.length }

    /// Where the caret can be put: the end of each line, not on a break and
    /// past a marker.
    var places: [Int] {
        lines.filter { !isBreak($0) }.map { NSMaxRange($0) - ($0.length > 0 && text.character(at: NSMaxRange($0) - 1) == 10 ? 1 : 0) }
    }

    mutating func write(_ edit: BlockGaps.Edit) {
        text = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
        caret = edit.caret
    }

    private mutating func key(_ range: NSRange, _ typed: String) {
        write(BlockGaps.change(range, typing: typed, selection: NSRange(location: caret, length: 0), in: text)
            ?? BlockGaps.Edit(range: range, text: typed, caret: range.location + (typed as NSString).length))
    }

    mutating func type(_ string: String) { key(NSRange(location: caret, length: 0), string) }

    /// The caret right after its line's marker, as the editors find it.
    private var marker: NSRange? {
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
        return ["- ", "# ", "> "].contains(before) ? NSRange(location: line.location, length: 2) : nil
    }

    /// An item, a quote or a heading with nothing in it: Return leaves it.
    var itemIsEmpty: Bool { marker != nil && text.substring(with: line).trimmingCharacters(in: .newlines).count == 2 }

    mutating func ret() {
        if let marker, itemIsEmpty {
            write(BlockGaps.emptying(marker, marker: true, in: text))
        } else {
            write(BlockGaps.returning(at: caret, in: text))
        }
    }

    mutating func backspace() {
        if let marker { return write(BlockGaps.emptying(marker, marker: true, in: text)) }
        key(NSRange(location: caret - 1, length: 1), "")
    }
}
