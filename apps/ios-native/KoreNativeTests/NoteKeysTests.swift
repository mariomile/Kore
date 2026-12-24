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

    var marked: String { NoteKeyCase.mark(text, selection) }

    mutating func press(_ key: NoteKeyCase.Key) {
        let string = text as NSString
        var plain = (range: selection, text: "")
        if case .type(let typed) = key { plain.text = typed }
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
        }
    }
}
