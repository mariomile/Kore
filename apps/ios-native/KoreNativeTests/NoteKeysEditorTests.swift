import XCTest
@testable import Kore_Native

/// The shared table of the keys on the real editor, as the keyboard presses
/// them. The Mac runs the same one on its own.
@MainActor
final class NoteKeysEditorTests: XCTestCase {
    func testEveryKeyLeavesWhatTheTableSays() throws {
        let harness = EditorHarness("")
        defer { harness.tearDown() }
        var unreachable: [String] = []
        for row in NoteKeyCase.all {
            // The page shows a Windows file's `\r\n` as `\n`, and writes it back at the save.
            let shown = { (marked: String) in marked.replacingOccurrences(of: "\r\n", with: "\n") }
            let (text, selection) = NoteKeyCase.parse(shown(row.start))
            try harness.open(text)
            harness.select(selection)
            // A caret never rests in a mark the page hides.
            guard harness.text == text, harness.view.selectedRange == selection else { unreachable.append(row.id); continue }
            for key in row.keys { press(key, in: harness) }
            let left = NoteKeyCase.mark(harness.text, harness.view.selectedRange)
            XCTAssertEqual(left, shown(row.expect), "\(row.id): \(row.start.debugDescription) gave \(left.debugDescription)")
        }
        // An empty note opens with its first line for the caret, and a table's dashes are out of sight.
        let expected = NoteKeyCase.all.filter { row in
            let (text, selection) = NoteKeyCase.parse(row.start)
            let line = NoteLine(at: selection.location, in: text as NSString)
            return row.start == "‸" || selection.length == 0 && !line.isLiteral && EditorSyntax.table(text as NSString, line.range)?.row == 1
        }
        XCTAssertEqual(unreachable, expected.map(\.id), "rows the editor never pressed a key in")
    }

    /// One Undo takes back what Numbered list and Indent wrote, all of it.
    func testUndoTakesANumberedListBackWhole() throws {
        let harness = EditorHarness("")
        defer { harness.tearDown() }
        for (start, key) in [("a‸", NoteKeyCase.Key.numbers), ("- t\n  - **1. One‸**\n\n    text", .numbers), ("⟦1) a\n\ntext\n\n2) b⟧", .numbers), ("- a\n\nb‸", .tab)] {
            let (text, selection) = NoteKeyCase.parse(start)
            try harness.open(text)
            harness.select(selection)
            press(key, in: harness)
            XCTAssertNotEqual(harness.text, text, "\(key) wrote nothing in \(start.debugDescription)")
            harness.undo()
            XCTAssertEqual(harness.text, text, "\(key) in \(start.debugDescription)")
        }
    }

    /// Each line and each cell takes its own marks, and one Undo takes them back.
    func testAMarkOverSeveralLinesIsOneStep() throws {
        let harness = EditorHarness("")
        defer { harness.tearDown() }
        for row in NoteKeyCase.marks {
            let (text, selection) = NoteKeyCase.parse(row.start)
            try harness.open(text)
            harness.select(selection)
            harness.command(.format(row.kind))
            XCTAssertEqual(harness.text, row.gives, row.start.debugDescription)
            harness.undo()
            XCTAssertEqual(harness.text, text, "undone: \(row.start.debugDescription)")
        }
    }

    /// Numbers written in the words of a paste are counted, and one Undo gives
    /// the words back as they came.
    func testAPasteCountsTheNumbersInItsWords() throws {
        let harness = EditorHarness("")
        defer { harness.tearDown() }
        for row in NoteKeyCase.pastes {
            let (text, selection) = NoteKeyCase.parse(row.start)
            try harness.open(text)
            harness.select(selection)
            harness.paste(row.pasted)
            XCTAssertEqual(NoteKeyCase.mark(harness.text, harness.view.selectedRange), row.gives ?? row.lands, row.id)
            if row.gives != nil {
                harness.undo()
                XCTAssertEqual(harness.text, NoteKeyCase.parse(row.lands).text, "\(row.id), one Undo")
            }
            harness.undo()
            XCTAssertEqual(harness.text, text, "\(row.id), all of it undone")
        }
    }

    private func press(_ key: NoteKeyCase.Key, in harness: EditorHarness) {
        switch key {
        case .enter: harness.ret()
        case .lineBreak: harness.command(.key(.lineBreak))
        case .backspace: harness.backspace()
        case .forwardDelete: harness.forwardDelete()
        case .tab: harness.tab()
        case .backtab: harness.shiftTab()
        case .numbers: harness.command(.numbers)
        // Lines come at once, as a paste writes them.
        case .type(let words): words.contains("\n") ? harness.key(words) : harness.type(words)
        case .pick(let command):
            harness.coordinator.updateSlash(in: harness.view)
            harness.coordinator.run(command)
        }
    }
}
