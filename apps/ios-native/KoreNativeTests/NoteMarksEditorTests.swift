import XCTest
@testable import Kore_Native

/// Obsidian's marks in the iPhone editor (NoteMarks, shared with the Mac):
/// a task's state by its box's mark, `%%comments%%` out of sight, `[^1]`
/// footnotes as small numbers a tap opens.
@MainActor final class NoteMarksEditorTests: XCTestCase {
    private func opened(_ content: String) -> EditorHarness {
        let h = EditorHarness("x")
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        h.caret((h.text as NSString).length)
        return h
    }

    private func at(_ h: EditorHarness, _ needle: String) -> Int { (h.text as NSString).range(of: needle).location }
    private func attribute(_ h: EditorHarness, _ key: NSAttributedString.Key, _ i: Int) -> Any? {
        h.view.textStorage.attribute(key, at: i, effectiveRange: nil)
    }
    private func alpha(_ h: EditorHarness, _ i: Int) -> CGFloat {
        var a: CGFloat = 0
        ((attribute(h, .foregroundColor, i) as? UIColor) ?? .black).resolvedColor(with: h.view.traitCollection).getWhite(nil, alpha: &a)
        return a
    }

    func testEachBoxMarkDrawsItsState() {
        let h = opened("- [/] Write\n- [-] Launch\n- [>] Video\n- [x] Done\n\nlast")
        defer { h.tearDown() }
        for (line, state) in [("- [/] Write", NoteMarks.TaskState.progress), ("- [-] Launch", .cancelled), ("- [>] Video", .deferred), ("- [x] Done", .done)] {
            XCTAssertEqual((attribute(h, .koreMarker, at(h, line)) as? ListMarker)?.kind, .task(state), line)
        }
        XCTAssertNotNil(attribute(h, .strikethroughStyle, at(h, "Launch")), "a dropped task is struck through")
        XCTAssertNil(attribute(h, .strikethroughStyle, at(h, "Video")), "a deferred one is not")
    }

    func testATapOnAnOpenStateBoxCompletesIt() {
        let h = opened("- [/] Write the landing\n\nlast")
        defer { h.tearDown() }
        let box = NSRange(location: 3, length: 1)
        XCTAssertFalse(h.coordinator.setDone(box, in: h.view), "in progress is open")
        XCTAssertTrue(h.text.hasPrefix("- [x] Write"))
        XCTAssertTrue(h.coordinator.setDone(box, in: h.view))
        XCTAssertTrue(h.text.hasPrefix("- [ ] Write"))
        h.coordinator.setTask(box, to: .deferred, in: h.view)
        XCTAssertTrue(h.text.hasPrefix("- [>] Write"), "the hold menu writes the picked mark")
    }

    func testCommentsAreHiddenAndTheFileKeepsThem() {
        let h = opened("Next steps. %%ask about the budget%% Then ship.\n\n%%a whole line%%\n\nlast")
        defer { h.tearDown() }
        XCTAssertEqual(alpha(h, at(h, "ask about")), 0, "an inline comment is out of sight")
        XCTAssertGreaterThan(alpha(h, at(h, "Then ship")), 0)
        let line = attribute(h, .paragraphStyle, at(h, "%%a whole")) as? NSParagraphStyle
        XCTAssertLessThan(line?.maximumLineHeight ?? 99, 1, "a comment-only line folds away")
        XCTAssertTrue(h.text.contains("%%ask about the budget%%"))
    }

    func testAFootnoteReadsAsARaisedNumberAndKnowsItsWords() {
        let h = opened("Kore ships in January.[^1]\n\n[^1]: After the beta.\n\nlast")
        defer { h.tearDown() }
        let one = at(h, "1]\n")
        XCTAssertEqual(attribute(h, .koreFootnote, one) as? String, "1")
        XCTAssertGreaterThan((attribute(h, .baselineOffset, one) as? CGFloat) ?? 0, 0, "the number is raised")
        XCTAssertEqual(alpha(h, at(h, "[^1]")), 0, "its brackets hide")
        XCTAssertEqual(NoteMarks.definitions(in: h.text)["1"], "After the beta.")
        let definition = (attribute(h, .font, at(h, "After")) as? UIFont)?.pointSize ?? 0
        XCTAssertEqual(definition, MarkdownStyler.footnoteSize, accuracy: 0.5, "the definition reads a size down")
        XCTAssertNotNil(NoteEditor.Coordinator.definitionLine("1", in: h.text as NSString))
    }
}
