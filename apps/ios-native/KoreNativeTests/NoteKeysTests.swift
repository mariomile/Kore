import XCTest
@testable import Kore_Native

/// The rules of the keys, without a screen (`NoteKeyCase` holds what each must leave).
final class NoteKeysTests: XCTestCase {
    func testEveryKeyLeavesWhatTheTableSays() {
        for row in NoteKeyCase.all {
            var note = KeyedNote(row.start)
            for key in row.keys { note.press(key) }
            XCTAssertEqual(note.marked, row.expect, "\(row.id): \(row.start.debugDescription) gave \(note.marked.debugDescription)")
        }
    }

    /// Indent and Outdent on the bar are lit exactly when `shifts` has something to move.
    func testCanShiftSaysWhatShiftsWouldDo() {
        let texts = ["Text\n\n# Title\n", "Text\n- a\n", "- a\n  - b\n", "Text\n  words set in\n", "```\n- code\n```\nText\n",
                     "```\n  - code\n```\n1. a\n", "- a\n  ```\n  - code\n  ```\n", "| - a | b |\n|---|---|\n", "a\r\n\t* b\r\n"]
        for text in texts {
            let t = text as NSString, all = NSRange(location: 0, length: t.length), fences = BlockModel.fences(in: t)
            for step in [1, -1] {
                let moves = BlockOps.shifts(of: all, by: step, unit: BlockModel.indentUnit(t), in: t, fences: fences)?.isEmpty == false
                XCTAssertEqual(BlockOps.canShift(all, by: step, in: t, fences: fences), moves, "\(text.debugDescription) by \(step)")
            }
        }
    }

    /// Selected blocks step together: an item carries what is under it once,
    /// words stay, and code at the margin keeps its own indents.
    func testBlocksStepTogether() {
        let cases: [(blocks: [String], step: Int, text: String, expect: String)] = [
            (["a", "  - b", "c"], 1, "- a\n  - b\n\nc\n", "  - a\n    - b\n\nc\n"),
            (["a", "Words", "last"], -1, "- a\n  - b\n\nWords\n\n  - last\n", "- a\n- b\n\nWords\n\n- last\n"),
            (["set in"], -1, "- a\n  set in\n", "- a\nset in\n"),
            (["```", "  - b"], -1, "```\n  code\n```\n- a\n  - b\n", "```\n  code\n```\n- a\n- b\n"),
        ]
        for (blocks, step, text, expect) in cases {
            let t = text as NSString, unit = BlockModel.indentUnit(t), fences = BlockModel.fences(in: t)
            let ranges = blocks.map { BlockModel.block(at: t.lineRange(for: NSRange(location: t.range(of: $0).location, length: 0)), in: t, fences: fences) }
            let edits = BlockOps.stepping(ranges, by: step, unit: unit, in: t, fences: fences).flatMap { BlockOps.shifts(ofEachLineIn: $0, by: step, unit: unit, in: t) }
            let whole = BlockOps.merged(edits, in: t)
            XCTAssertEqual(whole.map { t.replacingCharacters(in: $0.range, with: $0.replacement) } ?? text, expect, "\(blocks) by \(step)")
        }
    }

    /// Every pair of blocks, the caret everywhere, every key: no word is lost
    /// or split off its table, and Shift-Tab takes a Tab back.
    func testNoKeyLosesAWord() {
        for text in KeyedNote.pairs {
            for caret in 0...(text as NSString).length {
                let start = KeyedNote(text: text, caret: caret)
                for key in [NoteKeyCase.Key.enter, .lineBreak, .backspace, .forwardDelete, .tab, .backtab, .type(" ")] {
                    var note = start
                    note.press(key)
                    let story = "\(key) in \(start.marked.debugDescription) gave \(note.marked.debugDescription)"
                    XCTAssertLessThanOrEqual(NSMaxRange(note.selection), (note.text as NSString).length, story)
                    let gone = start.words.count - note.words.count
                    let mayDelete = key == .backspace || key == .forwardDelete
                    XCTAssertTrue(gone == 0 && note.words == start.words || mayDelete && gone == 1, story)
                    if key == .enter || mayDelete { XCTAssertGreaterThanOrEqual(note.wholeRows, start.wholeRows - (mayDelete ? 1 : 0), story) }
                    guard key == .tab, note.text != start.text else { continue }
                    note.press(note.text.contains("\t") && !start.text.contains("\t") ? .backspace : .backtab)
                    // Two lists one under the other are one, and count on.
                    let unnumbered = { (note: String) in note.filter { !$0.isNumber } }
                    XCTAssertEqual(unnumbered(note.text), unnumbered(start.text), "\(story), then back")
                }
            }
        }
    }
}

extension NoteKeysTests {
    /// Every pair of blocks, a pick everywhere the menu opens: no word is lost
    /// and no row or code block cut.
    func testNoPickBreaksABlock() {
        let commands: [SlashCommand] = [.heading2, .todo, .bullet, .numbered, .quote, .code, .table, .callout("note"), .divider, .embedLink, .link]
        for text in KeyedNote.pairs.map({ $0.replacingOccurrences(of: "[x]", with: "[ ]") }) {
            for caret in 0...(text as NSString).length {
                let typed = (text as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: "/")
                let start = KeyedNote(text: typed, caret: caret + 1), before = KeyedNote(text: text, caret: caret)
                guard SlashCommand.query(in: typed as NSString, caret: caret + 1) != nil, start.wholeRows == before.wholeRows, start.blocks == before.blocks else { continue }
                for command in SlashCommand.found(commands, by: "", at: caret + 1, in: typed as NSString) {
                    var note = start, alone = KeyedNote("/‸")
                    note.press(.pick(command))
                    alone.press(.pick(command))
                    let story = "\(command) in \(start.marked.debugDescription) gave \(note.marked.debugDescription)"
                    XCTAssertLessThanOrEqual(NSMaxRange(note.selection), (note.text as NSString).length, story)
                    XCTAssertEqual(note.words.count, start.words.count + alone.words.count, story)
                    XCTAssertGreaterThanOrEqual(note.wholeRows, before.wholeRows + alone.wholeRows, story)
                    XCTAssertGreaterThanOrEqual(note.blocks, before.blocks + alone.blocks, story)
                }
            }
        }
    }

    func testTheMenuKeepsOutOfCodeAndOfWhatATableCannotTake() {
        for (marked, opens) in [("/‸", true), ("a /‸", true), ("a/‸", false), ("```\n/‸\n```", false), ("~~~\n/‸", false), ("---\nx: /‸\n---\n", false)] {
            let (text, selection) = NoteKeyCase.parse(marked)
            XCTAssertEqual(SlashCommand.query(in: text as NSString, caret: selection.location) != nil, opens, marked)
        }
        let (row, selection) = NoteKeyCase.parse("| a /‸ | b |\n|---|---|\n| 1 | 2 |")
        XCTAssertEqual(SlashCommand.found([.heading1, .link, .table, .now], by: "", at: selection.location, in: row as NSString), [.link, .now], "in a table")
    }
}

/// A note the keys are pressed in: `NoteKeys` where it has a rule, else what a
/// plain text view does.
struct KeyedNote {
    var text: String
    var selection: NSRange
    private var substitution: NoteKeys.Substitution?

    init(_ marked: String) { (text, selection) = NoteKeyCase.parse(marked) }

    init(text: String, caret: Int) {
        self.text = text
        selection = NSRange(location: caret, length: 0)
    }

    /// Every pair of block kinds, none, one or two empty lines between them.
    static let pairs: [String] = {
        let kinds = ["abc", "- abc", "- a\n  - b", "- [x] abc", "1. abc\n2. d", "1. a\n  1. b\n2. c", "## abc", "> abc", "> [!note] T\n> b", "> - a\n> - b",
                     "```\nx\n- y\n```", "| a | b |\n|---|---|\n| 1 | 2 |", "***", "+ a\n  - b", "- ", "## ", "> "]
        return kinds.flatMap { above in
            (0...2).map { above + String(repeating: "\n", count: $0) }
                + kinds.flatMap { below in (1...3).map { above + String(repeating: "\n", count: $0) + below } }
        }
    }()

    /// The letters written, all marks and list numbers aside.
    var words: String { text.filter { $0.isLetter } }

    /// The lines that are a table's row, bar to bar.
    var wholeRows: Int { text.components(separatedBy: "\n").filter { $0.hasPrefix("|") && $0.hasSuffix("|") }.count }

    /// The tables, closed code blocks and callouts, each whole.
    var blocks: Int {
        let note = text as NSString
        var found = Set<Int>(), at = 0
        while at < note.length {
            let line = note.lineRange(for: NSRange(location: at, length: 0))
            if let whole = BlockModel.whole(at: line, in: note) { found.insert(whole.location) }
            at = NSMaxRange(line)
        }
        return found.count
    }

    var marked: String { NoteKeyCase.mark(text, selection) }

    mutating func press(_ key: NoteKeyCase.Key) {
        let string = text as NSString
        var plain = (range: selection, text: "")
        if case .type(let typed) = key { plain.text = typed }
        if case .pick = key { plain.range = NoteKeyCase.slash(in: string, at: selection) }
        if key == .backspace || key == .forwardDelete, selection.length == 0 {
            let at = key == .backspace ? selection.location - 1 : selection.location
            guard at >= 0, at < string.length else { return }
            plain.range = string.rangeOfComposedCharacterSequence(at: at)
        }
        let outcome = NoteKeys.press(key.pressed(deleting: plain.range), on: .init(text: string, selection: selection, substitution: substitution))
        substitution = outcome?.substitution
        guard let outcome else {
            text = string.replacingCharacters(in: plain.range, with: plain.text)
            selection = NSRange(location: plain.range.location + (plain.text as NSString).length, length: 0)
            return
        }
        text = outcome.edits.reduce(string) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString } as String
        selection = outcome.selection
    }
}

extension NoteKeyCase {
    /// The `/query` a pick stands on.
    static func slash(in text: NSString, at caret: NSRange) -> NSRange { SlashCommand.query(in: text, caret: caret.location)?.range ?? caret }
}

extension NoteKeyCase.Key {
    /// The key as the rules take it: a delete names what the text view would take.
    func pressed(deleting range: NSRange) -> NoteKeys.Key {
        switch self {
        case .enter: .enter
        case .lineBreak: .lineBreak
        case .tab: .tab
        case .backtab: .backtab
        case .backspace, .forwardDelete: .delete(range)
        case .type(let typed): .type(typed)
        case .pick(let command): .pick(command.pick(today: "2026-12-24", now: "9:41")!, over: range)
        }
    }
}
