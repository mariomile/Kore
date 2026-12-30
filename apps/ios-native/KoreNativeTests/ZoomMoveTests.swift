import XCTest
@testable import Kore_Native

/// What a zoom shows stays on its block, whatever changes the note: a key in
/// the page is asked about its first line, which has to be all there.
final class ZoomMoveTests: XCTestCase {
    /// A note as the editors keep it: its text, its Undo, what the zoom shows.
    private final class Note {
        private(set) var text: NSString
        private(set) var zoom: NSRange?
        var selection: NSRange
        private let history: TextHistory

        init(_ marked: String) {
            let (text, selection) = NoteKeyCase.parse(marked)
            (self.text, self.selection, history) = (text as NSString, selection, TextHistory(text as NSString))
        }

        /// The lines on show, `·` for a place where they start or end inside one.
        var shown: String {
            guard let zoom, NSMaxRange(zoom) <= text.length else { return "out of the note" }
            let isWhole = { (at: Int) in at == 0 || at == self.text.length || self.text.character(at: at - 1) == 10 }
            return (isWhole(zoom.location) ? "" : "·") + text.substring(with: zoom) + (isWhole(NSMaxRange(zoom)) ? "" : "·")
        }

        func zoom(into line: String) {
            history.endTurn(selection: selection, isComposing: false)
            let at = text.range(of: line)
            zoom = BlockModel.zoomRange(in: text, at: at.location)
            selection = NSRange(location: NSMaxRange(at), length: 0)
        }

        func press(_ key: NoteKeyCase.Key) {
            history.endTurn(selection: selection, isComposing: false)
            let back = key == .backspace && selection.length == 0
            guard !back || selection.location > 0, key != .forwardDelete || selection.location < text.length else { return }
            let over = selection.length > 0 ? selection : NSRange(location: selection.location - (back ? 1 : 0), length: back || key == .forwardDelete ? 1 : 0)
            var typed = ""
            if case .type(let words) = key { typed = words }
            history.willEdit(selection: selection)
            let outcome = NoteKeys.press(key.pressed(deleting: over), on: .init(text: text, selection: selection), open: .init(zoom: zoom, inPlace: []))
                ?? .init(edits: [.init(range: over, text: typed, caret: 0)], selection: NSRange(location: over.location + (typed as NSString).length, length: 0))
            for edit in outcome.edits { write(edit.range, edit.text) }
            selection = outcome.selection
            history.endTurn(selection: selection, isComposing: false)
        }

        func paste(_ words: String) {
            history.willEdit(selection: selection)
            write(selection, words)
            selection = NSRange(location: selection.location + (words as NSString).length, length: 0)
            history.endTurn(selection: selection, isComposing: false)
        }

        func undo() { history.undo(write: { self.write($0.range, $0.string) }, settle: { self.selection = $0 }) }
        func redo() { history.redo(write: { self.write($0.range, $0.string) }, settle: { self.selection = $0 }) }

        /// Another device's text comes in.
        func sync(_ next: String) {
            let change = TextChange(from: text as String, to: next)
            let caret = change.moved(selection.location)
            write(change.range, change.string)
            selection = NSRange(location: min(caret, text.length), length: 0)
            history.clear(text)
        }

        private func write(_ range: NSRange, _ string: String) {
            text = text.replacingCharacters(in: range, with: string) as NSString
            let written = (string as NSString).length, delta = written - range.length
            zoom = zoom.map { BlockModel.moved($0, replacing: range, by: delta, in: text).zoom }
            history.changed(to: text, edited: NSRange(location: range.location, length: written), delta: delta)
        }
    }

    /// Written under a block, which is then opened: Undo takes back what the page does not show.
    func testUndoUnderAnOpenBlockLeavesItsLine() {
        for (start, line, words) in [("- a‸", "- a", "two"), ("- Trip\n  - ab‸\n- Next", "  - ab", "c"), ("- a‸\n- Next", "- a", "two")] {
            let note = Note(start)
            note.press(.enter)
            for letter in words { note.press(.type(String(letter))) }
            note.zoom(into: line)
            for _ in words { note.undo() }
            note.undo()
            XCTAssertEqual(note.shown.trimmingCharacters(in: .newlines), line, start.debugDescription)
            note.press(.tab)
            note.press(.type("x"))
            XCTAssertTrue(note.shown.contains("x"), start.debugDescription)
        }
    }

    func testUndoOfAPasteUnderAnOpenBlockLeavesItsLine() {
        let note = Note("- one‸\n- Next")
        note.paste("\n- two\n- three\n- four")
        note.zoom(into: "- one")
        note.undo()
        XCTAssertEqual(note.shown, "- one\n")
    }

    /// The next line changes on another device: the page shows neither less nor more.
    func testALineUnderAnOpenBlockChangesElsewhere() {
        for next in ["- a\n- c", "- a\n- much longer words\n- c", "- a\n- c\n- b, and more"] {
            let note = Note("- a\n- b, and more\n- c‸")
            note.zoom(into: "- a")
            note.sync(next)
            XCTAssertEqual(note.shown, "- a\n", next.debugDescription)
        }
    }

    /// The open block's own line goes: the page shows the block it went into.
    func testTheOpenBlocksLineIsTakenBack() {
        let note = Note("- one\n  - under‸")
        note.press(.enter)
        note.press(.type("x"))
        note.zoom(into: "  - x")
        note.undo()
        note.undo()
        XCTAssertEqual(note.shown, "  - under")
    }

    /// What the page itself grows by stays in it: a block put under its last line, and its Undo.
    func testABlockWrittenAtThePagesEndIsInIt() {
        let text = "- a\n- new\n- b" as NSString, zoom = NSRange(location: 0, length: 4)
        XCTAssertEqual(BlockModel.moved(zoom, replacing: NSRange(location: 4, length: 0), by: 6, in: text).zoom, NSRange(location: 0, length: 10))
        XCTAssertEqual(BlockModel.moved(NSRange(location: 0, length: 10), replacing: NSRange(location: 4, length: 6), by: -6, in: "- a\n- b" as NSString).zoom, zoom)
    }

    /// The open line written again as long as it was, with the one above: the page stays on it.
    func testAChangeAsLongAsWhatItReplacesMovesNothing() {
        let zoom = NSRange(location: 4, length: 4), moved = BlockModel.moved(zoom, replacing: NSRange(location: 2, length: 5), by: 0, in: "- x\n- y\n- c" as NSString)
        XCTAssertEqual(moved.zoom, zoom)
        XCTAssertFalse(moved.elsewhere)
    }

    /// Any keys, Undo, Redo and changes from elsewhere: the page is always
    /// whole lines of the note, its title's marker and all.
    func testThePageIsWholeLinesWhateverChangesTheNote() {
        let notes = ["- a\n- b\n  - c\n  - \n- d", "# T\n\nwords\n\n- a\n\t- bb ^page-ab12cd\n\t\t- c\n\n## U\nx\n- [ ] t", "1. a\n2. b\n   - c\n\n   words\n3. d\n", "- "]
        for seed in 1...1_500 as ClosedRange<UInt64> {
            var state = seed &* 0x9E37_79B9_7F4A_7C15
            func random(_ below: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(max(1, below)))
            }
            let start = notes[random(notes.count)], note = Note(start + "‸")
            var steps: [String] = []
            for _ in 0..<14 {
                let step = random(12), at = random(note.text.length + 1)
                steps.append("\(step) at \(at), \(note.selection)")
                switch step {
                case 0: note.selection = NSRange(location: at, length: 0)
                case 1, 2: if note.text.length > 0 { note.zoom(into: note.text.substring(with: note.text.lineRange(for: NSRange(location: min(at, note.text.length - 1), length: 0)))) }
                case 3, 4: note.undo()
                case 5: note.redo()
                case 6: note.press([.tab, .backtab, .numbers][random(3)])
                case 7: note.press(.enter)
                case 8: note.press([.backspace, .forwardDelete][random(2)])
                case 9: note.paste(["\n- p\n- q", "z\n", "\n  - r"][random(3)])
                case 10:
                    var lines = (note.text as String).components(separatedBy: "\n")
                    let line = random(lines.count)
                    if random(2) == 0 { lines.remove(at: line) } else { lines[line] = ["- s", "", "  - tttt"][random(3)] }
                    note.sync(lines.joined(separator: "\n"))
                default: note.press(.type("w"))
                }
                guard let zoom = note.zoom else { continue }
                let line = zoom.length > 0 ? ZoomedItem(zoom, in: note.text) : nil
                guard !note.shown.contains("·"), note.shown != "out of the note", line.map({ $0.title(in: note.text).location <= NSMaxRange(zoom) }) != false else {
                    return XCTFail("seed \(seed), \(steps): the page is \(note.shown.debugDescription) of \(note.text)")
                }
            }
        }
    }
}
