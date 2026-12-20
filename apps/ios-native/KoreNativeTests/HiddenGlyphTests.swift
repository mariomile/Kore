import XCTest
@testable import Kore_Native

/// The TextKit 1 engine (`-KoreTK1 YES`): syntax away from the caret has no
/// glyph, the caret never stands in it, the text is never touched, and an
/// edit lays out only what is around it.
@MainActor
final class HiddenGlyphTests: XCTestCase {
    private func open(_ text: String, caret: Int) throws -> (h: EditorHarness, layout: KoreLayoutManager) {
        let h = EditorHarness(raw: text, selection: NSRange(location: caret, length: 0), textKit1: true)
        h.caret(caret)
        return (h, try XCTUnwrap(h.view.tk1, "the note opened on TextKit 1"))
    }

    private func caretRect(_ h: EditorHarness, at offset: Int) throws -> CGRect {
        h.view.caretRect(for: try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: offset)))
    }

    /// Strictly between two hidden characters.
    private func isInsideHidden(_ offset: Int, _ storage: NSTextStorage) -> Bool {
        guard offset > 0, offset < storage.length else { return false }
        return storage.attribute(.koreHidden, at: offset - 1, effectiveRange: nil) != nil
            && storage.attribute(.koreHidden, at: offset, effectiveRange: nil) != nil
    }

    func testEachEngineOpens() {
        let old = EditorHarness("a|", textKit1: false)
        XCTAssertNil(old.view.tk1)
        XCTAssertNotNil(old.view.textLayoutManager)
        old.tearDown()
        let new = EditorHarness("a|", textKit1: true)
        XCTAssertNotNil(new.view.tk1)
        XCTAssertNil(new.view.textLayoutManager)
        new.tearDown()
    }

    func testMarkersHaveNoGlyph() throws {
        for (line, marker) in [("# Title", 2), ("- item", 2), ("- [ ] task", 6), ("- [x] done", 6)] {
            let text = "words\n\(line)\nend"
            let (h, layout) = try open(text, caret: 0)
            defer { h.tearDown() }
            let start = 6
            layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: h.view.textStorage.length))
            for i in 0..<(line as NSString).length {
                let hidden = layout.isHidden(glyph: layout.glyphIndexForCharacter(at: start + i))
                XCTAssertEqual(hidden, i < marker, "\(line.debugDescription) character \(i)")
            }
            // The line end keeps its glyph: without it two lines are one.
            let end = start + (line as NSString).length
            XCTAssertFalse(layout.isHidden(glyph: layout.glyphIndexForCharacter(at: end)), line)
            XCTAssertEqual(h.text, text)
        }
    }

    /// The marker shows on the heading's own line, and goes again.
    func testGlyphsFollowTheCaret() throws {
        let (h, layout) = try open("# Title\nwords", caret: 10)
        defer { h.tearDown() }
        let shows = { !layout.isHidden(glyph: layout.glyphIndexForCharacter(at: 0)) }
        XCTAssertFalse(shows())
        h.caret(4)
        XCTAssertTrue(shows(), "the caret's line shows its syntax")
        h.caret(10)
        XCTAssertFalse(shows(), "and hides it once the caret left")
    }

    func testTheCaretStandsBeforeTheFirstLetter() throws {
        for (marked, start) in [("|czqrdg", 0), ("# |czqrdg", 2), ("- |czqrdg", 2), ("- [ ] |czqrdg", 6), ("1. |czqrdg", 3), ("a\n\t- |czqrdg", 5)] {
            let h = EditorHarness(marked, textKit1: true)
            defer { h.tearDown() }
            let from = try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: start))
            let to = try XCTUnwrap(h.view.position(from: from, offset: 1))
            let letter = h.view.firstRect(for: try XCTUnwrap(h.view.textRange(from: from, to: to)))
            let caret = h.caretRect
            XCTAssertLessThanOrEqual(caret.midX, letter.minX + 0.5, "\(marked.debugDescription) caret \(caret) letter \(letter)")
            XCTAssertGreaterThanOrEqual(caret.midX, letter.minX - 2.5, "\(marked.debugDescription) caret \(caret) letter \(letter)")
        }
    }

    /// Hidden syntax has no width: both sides of it are one place.
    func testTheCaretIsInOnePlaceOnBothSidesOfAHiddenMarker() throws {
        let (h, _) = try open("# Title\n- [ ] task\nend", caret: 20)
        defer { h.tearDown() }
        for (before, after) in [(0, 2), (8, 14)] {
            XCTAssertEqual(try caretRect(h, at: before).minX, try caretRect(h, at: after).minX, accuracy: 0.5, "offsets \(before) and \(after)")
        }
    }

    /// An empty item, and the empty last line under anything, take a caret
    /// as tall as the text; an item's line does not grow with its first letter.
    func testEmptyLinesAreFullHeight() throws {
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        for marked in ["|", "- |", "- [ ] |", "a\n- |", "# Title\n|", "- item\n|", "a\n\n|"] {
            let h = EditorHarness(marked, textKit1: true)
            defer { h.tearDown() }
            XCTAssertEqual(h.caretRect.height, body, accuracy: 1, "\(marked.debugDescription) caret \(h.caretRect)")
        }
        let h = EditorHarness("a\n- |", textKit1: true)
        defer { h.tearDown() }
        let empty = h.caretRect
        h.type("b")
        XCTAssertEqual(h.caretRect.minY, empty.minY, accuracy: 1, "the first letter moved the line")
    }

    func testTheCaretNeverStopsInsideHiddenSyntax() throws {
        let text = "# Title\n\n- one\n\t- two **bold** words\n- [ ] task\n1. first\n\t2. nested\n## `code` and [[Link]]\n\nend\n"
        let (h, _) = try open(text, caret: 0)
        defer { h.tearDown() }
        let length = (text as NSString).length
        for offset in Array(0...length) + (0...length).reversed() {
            h.caret(offset)
            let at = h.view.selectedRange.location
            XCTAssertFalse(isInsideHidden(at, h.view.textStorage), "asked for \(offset), stands at \(at)")
        }
        XCTAssertEqual(h.text, text)
    }

    func testOpenEditUndoGivesTheSameBytes() throws {
        let text = "# Title\n\nwords **bold** here\n- one\n\t- two\n- [ ] task\n1. first\n\nend\n"
        let (h, _) = try open(text, caret: 7)
        defer { h.tearDown() }
        h.save()
        XCTAssertEqual(h.file, text, "opening changes nothing")
        h.type(" more")
        h.caret((h.text as NSString).range(of: "one").location + 3)
        h.ret()
        h.type("new")
        h.caret((h.text as NSString).range(of: "task").location)
        h.command(.toggleDone)
        XCTAssertTrue(h.text.contains("- [x] task"))
        h.save()
        XCTAssertEqual(h.file, h.text, "the file is the text on the page")
        var steps = 0
        while h.view.undoManager?.canUndo == true, steps < 50 {
            h.undo()
            steps += 1
        }
        XCTAssertEqual(h.text, text, "undone to the start")
        h.save()
        XCTAssertEqual(h.file, text)
    }

    // MARK: Long notes

    /// Hears what the note's own layout manager hears.
    private final class Listener: NSLayoutManager {
        var invalidated: [NSRange] = []
        override func processEditing(
            for textStorage: NSTextStorage,
            edited editMask: NSTextStorage.EditActions,
            range newCharRange: NSRange,
            changeInLength delta: Int,
            invalidatedRange invalidatedCharRange: NSRange
        ) {
            invalidated.append(invalidatedCharRange)
            super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
        }
    }

    func testAnEditInALongNoteInvalidatesOnlyNearbyLines() throws {
        let lines = (0..<5000).map { $0 % 10 == 0 ? "## Part \($0)" : $0 % 3 == 0 ? "- [ ] task \($0)" : "Some plain words on line \($0)" }
        let text = lines.joined(separator: "\n")
        let (h, _) = try open(text, caret: 0)
        defer { h.tearDown() }
        let fill = try XCTUnwrap(h.view.fill)
        let deadline = Date().addingTimeInterval(60)
        while !fill.isFull, Date() < deadline { EditorHarness.spin(0.02) }
        XCTAssertTrue(fill.isFull, "the note filled in")

        let listener = Listener()
        h.view.textStorage.addLayoutManager(listener)
        defer { h.view.textStorage.removeLayoutManager(listener) }
        // Neither line is next to the other: the caret goes from the top of
        // the note to its middle, and a letter is typed there.
        let middle = (text as NSString).range(of: "words on line 2501").location
        h.caret(middle)
        h.type("x")
        XCTAssertFalse(listener.invalidated.isEmpty)
        for range in listener.invalidated {
            XCTAssertLessThan(range.length, 300, "invalidated \(range)")
            XCTAssertTrue(range.location < 300 || abs(range.location - middle) < 300, "invalidated \(range), the caret is at \(middle)")
        }
    }

    /// Each item's hidden marker is laid out on the item's own line, so the
    /// dot is drawn there and every paragraph keeps its spacing: TextKit 1
    /// hung glyphless markers on the line above, which drew each dot a line
    /// too high and dropped the gap between items.
    func testListItemsKeepTheirLineAndSpacing() throws {
        let text = "Some words that run long enough to wrap onto a second line here\n- first item\n- second item\n\t- nested item\nend"
        let (h, layout) = try open(text, caret: (text as NSString).length)
        defer { h.tearDown() }
        let ns = text as NSString
        var tops: [CGFloat] = []
        for item in ["first item", "second item", "nested item", "end"] {
            let letter = ns.range(of: item).location
            let marker = ns.lineRange(for: NSRange(location: letter, length: 0)).location
            let words = try XCTUnwrap(layout.line(at: letter))
            XCTAssertEqual(try XCTUnwrap(layout.line(at: marker)).rect.minY, words.rect.minY, accuracy: 0.5, "\(item): marker on its own line")
            tops.append(words.rect.minY)
        }
        for (k, item) in ["first item", "second item", "nested item"].enumerated() {
            let letter = ns.range(of: item).location
            let gap = try XCTUnwrap(h.view.textStorage.attribute(.paragraphStyle, at: letter, effectiveRange: nil) as? NSParagraphStyle).paragraphSpacing
            let used = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: letter), effectiveRange: nil).height
            // "end" right under the last item is its lazy continuation: no gap there.
            if item != "nested item" { XCTAssertGreaterThan(gap, 0, item) }
            XCTAssertEqual(tops[k + 1] - tops[k], used + gap, accuracy: 0.5, "\(item) keeps its paragraph spacing")
        }
    }

    /// A hidden marker takes no room: the letter stands where an item's text starts.
    func testAHiddenMarkerTakesNoRoom() throws {
        let text = "words\n- item\nend"
        let (h, layout) = try open(text, caret: 0)
        defer { h.tearDown() }
        let ns = text as NSString
        let marker = ns.range(of: "- ").location, letter = ns.range(of: "item").location
        let x = { layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: $0)).x }
        XCTAssertEqual(x(letter), x(marker), accuracy: 0.5, "the marker has no advance")
    }

    /// A hidden backtick takes no code chip with it.
    func testHiddenSyntaxHasNoBackground() throws {
        let text = "- `engine` words\nend"
        let (h, _) = try open(text, caret: (text as NSString).length)
        defer { h.tearDown() }
        let storage = h.view.textStorage
        let tick = (text as NSString).range(of: "`").location
        XCTAssertNotNil(storage.attribute(.koreHidden, at: tick, effectiveRange: nil), "the backtick is hidden")
        let fill = storage.attribute(.backgroundColor, at: tick, effectiveRange: nil) as? UIColor
        XCTAssertEqual(fill?.cgColor.alpha ?? 0, 0, "no chip under the hidden backtick")
    }

    /// The outline rail follows the page: TextKit 1 has no layout fragments
    /// to read, so the section comes from the line a third down the page.
    func testTheOutlineFollowsTheScroll() throws {
        let body = (0..<30).map { "Line \($0) of a long note with some words in it." }.joined(separator: "\n") + "\n"
        let text = (0..<6).map { "## Section \($0)\n" + body }.joined()
        let (h, _) = try open(text, caret: 0)
        defer { h.tearDown() }
        h.view.layoutIfNeeded()
        let outline = try XCTUnwrap(h.view.outline, "the note has its outline rail")
        outline.show(OutlineRail.headings(in: text))
        let ns = text as NSString
        let jump = try XCTUnwrap(outline.onJump, "the rail can jump")
        for section in [4, 2, 0] {
            let heading = ns.range(of: "## Section \(section)").location
            // As a tap on the rail does: the heading near the page's top.
            jump(heading)
            EditorHarness.spin(0.7)
            // Asked of the page, not of the jump that just lit it.
            h.view.picked = nil
            let want = outline.entries.firstIndex { $0.location == heading }
            XCTAssertNotNil(want, "section \(section) is in the outline")
            XCTAssertEqual(h.view.currentSection(), want, "section \(section) is the one on screen, offset \(h.view.contentOffset.y)")
        }
    }

    /// The page's place (kept across a reload or a resize) is read and
    /// gone back to on TextKit 1 too.
    func testThePlaceOnScreenIsKept() throws {
        let body = (0..<30).map { "Line \($0) of a long note with some words in it." }.joined(separator: "\n") + "\n"
        let text = (0..<6).map { "## Section \($0)\n" + body }.joined()
        let (h, _) = try open(text, caret: 0)
        defer { h.tearDown() }
        h.view.layoutIfNeeded()
        h.view.go(to: NoteTextView.Place(offset: (text as NSString).range(of: "Line 7 of", options: [], range: NSRange(location: (text as NSString).range(of: "## Section 3").location, length: 400)).location, y: 40))
        h.view.layoutIfNeeded()
        let there = h.view.contentOffset.y
        XCTAssertGreaterThan(there, 500, "the page went down the note")
        let place = try XCTUnwrap(h.view.place(), "the place on screen is read")
        h.view.setContentOffset(CGPoint(x: 0, y: 0), animated: false)
        h.view.layoutIfNeeded()
        h.view.go(to: place)
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.view.contentOffset.y, there, accuracy: 2, "the page is back where it was")
    }
}
