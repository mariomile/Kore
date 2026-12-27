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
        XCTAssertLessThan(unreachable.count, 2, "rows the editor never pressed a key in: \(unreachable)")
    }

    private func press(_ key: NoteKeyCase.Key, in harness: EditorHarness) {
        switch key {
        case .enter: harness.ret()
        case .lineBreak: harness.command(.key(.lineBreak))
        case .backspace: harness.backspace()
        case .forwardDelete: harness.forwardDelete()
        case .tab: harness.tab()
        case .backtab: harness.shiftTab()
        // Lines come at once, as a paste writes them.
        case .type(let words): words.contains("\n") ? harness.key(words) : harness.type(words)
        case .pick(let command):
            harness.coordinator.updateSlash(in: harness.view)
            harness.coordinator.run(command)
        }
    }
}
