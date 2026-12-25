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
            let (text, selection) = NoteKeyCase.parse(row.start)
            try harness.open(text)
            harness.select(selection)
            // A caret never rests in a mark the page hides.
            guard harness.text == text, harness.view.selectedRange == selection else { unreachable.append(row.id); continue }
            for key in row.keys { press(key, in: harness) }
            let left = NoteKeyCase.mark(harness.text, harness.view.selectedRange)
            XCTAssertEqual(left, row.expect, "\(row.id): \(row.start.debugDescription) gave \(left.debugDescription)")
        }
        XCTAssertLessThan(unreachable.count, 5, "rows the editor never pressed a key in: \(unreachable)")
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

    private func press(_ key: NoteKeyCase.Key, in harness: EditorHarness) {
        switch key {
        case .enter: harness.ret()
        case .lineBreak: harness.command(.key(.lineBreak))
        case .backspace: harness.backspace()
        case .forwardDelete: harness.forwardDelete()
        case .tab: harness.tab()
        case .backtab: harness.shiftTab()
        case .numbers: harness.command(.numbers)
        case .type(let words): harness.type(words)
        case .pick(let command):
            harness.coordinator.updateSlash(in: harness.view)
            harness.coordinator.run(command)
        }
    }
}
