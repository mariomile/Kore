import XCTest
@testable import Kore_Native

/// Composition (Japanese, Chinese, Korean, dictation) and autocorrect,
/// driven through UITextInput as the keyboard drives it.
@MainActor
final class EditorIMETests: XCTestCase {
    private func compose(_ h: EditorHarness, _ steps: [String]) {
        for s in steps {
            h.view.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0))
            EditorHarness.spin(0)
        }
    }

    private func commit(_ h: EditorHarness) {
        h.view.unmarkText()
        h.coordinator.textViewDidChange(h.view)
        EditorHarness.spin(0)
    }

    func testIME01_kanaCompositionCommitsIntactAndUndoesInOne() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        compose(h, ["に", "にほ", "にほん", "日本"])
        XCTAssertNotNil(h.view.markedTextRange, "IME-01: still composing")
        XCTAssertEqual(h.text, "- a日本", "IME-01: no list rule touched the marked text")
        commit(h)
        XCTAssertEqual(h.marked, "- a日本|", "IME-01: committed intact")
        h.save()
        XCTAssertEqual(h.file, "- a日本", "IME-01: the file is the committed text")
        var n = 0
        while h.view.undoManager?.canUndo == true, n < 10 { h.undo(); n += 1 }
        XCTAssertEqual(NoteEditor.Coordinator.unseeded(h.text), "- a", "IME-01: undo gives the text before the composition")
    }

    func testIME03_hangulInABulletKeepsTheMarker() {
        let h = EditorHarness("- |")
        defer { h.tearDown() }
        compose(h, ["ㅎ", "하", "한"])
        commit(h)
        compose(h, ["ㄱ", "그", "글"])
        commit(h)
        XCTAssertEqual(h.marked, "- 한글|", "IME-03: syllables compose after the marker")
    }

    /// The selected item keeps its line and its marker, as with typed letters.
    func testIME21_aWordComposedOverABlockTakesItsWordsAlone() {
        let h = EditorHarness("- a\n[- b\n]- c")
        defer { h.tearDown() }
        compose(h, ["に", "日本"])
        commit(h)
        XCTAssertEqual(h.marked, "- a\n- 日本|\n- c", "IME-21: the item under it stays on its line")
    }

    func testIME22_aWordComposedOnADividerGoesUnderIt() {
        let h = EditorHarness("a\n\n[---]\n\nb")
        defer { h.tearDown() }
        compose(h, ["に", "日本"])
        commit(h)
        // The empty line that a typed letter adds under itself is not added to a composed word, here as on any line.
        XCTAssertEqual(h.marked, "a\n\n---\n\n日本|\nb", "IME-22: the divider stays")
    }

    func testIME04_returnThatCommitsACandidateIsNotAListReturn() {
        let h = EditorHarness("- |")
        defer { h.tearDown() }
        compose(h, ["zhong", "中"])
        // The keyboard takes this Return for the candidate: the page leaves it alone.
        XCTAssertTrue(h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: "\n"), "IME-04: Return is the keyboard's")
        XCTAssertNotNil(h.view.markedTextRange, "IME-04: still composing")
        commit(h)
        XCTAssertEqual(h.marked, "- 中|", "IME-02/04: committing adds no new bullet")
    }

    func testIME05_compositionAtTheEndOfAHeadingKeepsItsStyle() {
        let h = EditorHarness("## Ti|")
        defer { h.tearDown() }
        let size = (h.view.textStorage.attribute(.font, at: 3, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        compose(h, ["と", "とう"])
        commit(h)
        let after = (h.view.textStorage.attribute(.font, at: 6, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        XCTAssertEqual(after, size, accuracy: 0.5, "IME-05: the composed words take the heading's size")
    }

    func testIME07_aFileChangeMidCompositionWaitsForTheCommit() {
        let h = EditorHarness("a\nb|")
        defer { h.tearDown() }
        h.save()
        compose(h, ["に", "にほ"])
        h.diskChange("A\nb")
        XCTAssertNotNil(h.view.markedTextRange, "IME-07: the composition survives the file change")
        XCTAssertTrue(h.text.hasSuffix("bにほ"), "IME-07: nothing inserted into the marked text, got \(h.text.debugDescription)")
        compose(h, ["日本"])
        commit(h)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "A\nb日本", "IME-07: after the commit both land, got \(h.text.debugDescription)")
    }

    func testIME10_aSaveDuringCompositionWritesNoHalfComposedText() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.save()
        compose(h, ["に", "にほ"])
        h.coordinator.flush()
        EditorHarness.spin(1.1)
        XCTAssertFalse(h.file.contains("にほ"), "IME-10: the file never holds marked text, got \(h.file.debugDescription)")
        compose(h, ["日本"])
        commit(h)
        h.save()
        XCTAssertEqual(h.file, "a日本", "IME-10: the committed words are saved")
    }

    func testIME13_boldAfterACompositionIsUndoneAlone() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        compose(h, ["に", "日本"])
        commit(h)
        h.select(NSRange(location: 3, length: 2))
        h.bar(.bold)
        XCTAssertEqual(h.text, "- a**日本**", "IME-13: bold")
        h.undo()
        XCTAssertEqual(h.text, "- a日本", "IME-13: Undo takes the bold back and leaves the word")
    }

    func testIME11_autocorrectIsOneUndoStep() {
        let h = EditorHarness("- teh|")
        defer { h.tearDown() }
        let start = h.view.position(from: h.view.beginningOfDocument, offset: 2)!
        let end = h.view.position(from: start, offset: 3)!
        h.view.replace(h.view.textRange(from: start, to: end)!, withText: "the")
        EditorHarness.spin(0)
        XCTAssertEqual(h.text, "- the", "IME-11: corrected")
        h.undo()
        XCTAssertEqual(h.text, "- teh", "IME-11: one undo restores the typed word")
    }
}
