import XCTest
@testable import Kore_Native

/// A long note fills in behind the reader (`PageFill`): what is on screen is
/// styled at once, the rest over the next frames. Whatever the reader does
/// meanwhile, the note must end up exactly as if it had been styled whole,
/// and the page must hold still.
@MainActor
final class LongNoteTests: XCTestCase {
    /// About 120 KB with every kind of block, so slices end inside each.
    nonisolated private static let long: String = {
        var out = "---\ntype: note\nstatus: open\n---\n# A long note\n\n"
        for i in 0..<150 {
            out += "## Part \(i % 40)\n\n"
            out += "Words **in bold** and a [[Wiki link]] with `code`, then some more words that wrap onto a second line of the page \(i).\n\n"
            out += "- one\n- [ ] a task to do \(i)\n  - nested under it\n    and a lazy line\n1. first\n2. second\n\n"
            if i % 5 == 0 { out += "```swift\nlet a = \(i) // a comment\nprint(a)\n```\n\n" }
            if i % 7 == 0 { out += "> [!note]- Folded \(i)\n> hidden words\n> and more\n\n" }
            if i % 9 == 0 { out += "| Name | Count |\n|---|---|\n| rows | \(i) |\n| more | 2 |\n\n" }
            if i % 11 == 0 { out += "> a quote\n> on two lines\n\n" }
            out += "### Detail \(i)\n\nA shorter paragraph about part \(i), needle\(i).\n\n"
            out += String(repeating: "Plain prose that fills the page out to a fair length. ", count: 6) + "\n\n"
        }
        return out + "The last line.\n"
    }()

    private func open(_ text: String = long, caret: Int = 36) -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: caret, length: 0))
        XCTAssertFalse(h.view.fill!.isFull, "the note is long enough to still be filling in")
        return h
    }

    /// How every stretch of the text is drawn, comparable between passes.
    private func look(_ storage: NSTextStorage) -> [String] {
        func describe(_ value: Any) -> String {
            switch value {
            case let color as UIColor: return "\(color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor.components ?? [])"
            case let font as UIFont: return "\(font.fontName) \(font.pointSize)"
            case let style as NSParagraphStyle: return style.description
            case let object as NSObject where Mirror(reflecting: object).children.isEmpty == false:
                return Mirror(reflecting: object).children.map { "\($0.label ?? ""):\(describe($0.value))" }.joined(separator: ",")
            default: return "\(value)"
            }
        }
        var out: [String] = []
        let text = storage.string as NSString
        var start = 0
        while start < text.length {
            let paragraph = text.paragraphRange(for: NSRange(location: start, length: 0))
            // A paragraph is laid out by its first character's style.
            out.append("\(paragraph) " + describe(storage.attribute(.paragraphStyle, at: start, effectiveRange: nil)!))
            var runs: [(text: String, look: String)] = []
            storage.enumerateAttributes(in: paragraph) { attributes, range, _ in
                let look = attributes.filter { $0.key != .paragraphStyle }.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\(describe($0.value))" }.joined(separator: " ")
                if runs.last?.look == look { runs[runs.count - 1].text += text.substring(with: range) } else { runs.append((text.substring(with: range), look)) }
            }
            out += runs.map { "\($0.text.debugDescription) \($0.look)" }
            start = NSMaxRange(paragraph)
        }
        return out
    }

    /// The note looks as one whole pass over its text draws it.
    private func assertStyledWhole(_ h: EditorHarness, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let sliced = look(h.view.textStorage)
        h.coordinator.styler.shown = nil
        h.view.textStorage.beginEditing()
        h.coordinator.styler.restyleAll(h.view.textStorage)
        h.view.textStorage.endEditing()
        let whole = look(h.view.textStorage)
        let differs = zip(sliced, whole).first { $0 != $1 }.map { ($0.0.replacingOccurrences(of: "\n", with: " "), $0.1.replacingOccurrences(of: "\n", with: " ")) }
        XCTAssertTrue(sliced == whole, "\(what): sliced \(differs?.0 ?? "\(sliced.count)") whole \(differs?.1 ?? "\(whole.count)")", file: file, line: line)
    }

    /// Nothing on screen waits for its style.
    private func assertShownIsStyled(_ h: EditorHarness, file: StaticString = #filePath, line: UInt = #line) {
        guard let shown = h.view.textOnScreen(around: 0) else { return XCTFail("nothing on screen", file: file, line: line) }
        XCTAssertFalse(h.coordinator.styler.pending.intersects(integersIn: Range(shown)!), "unstyled text on screen", file: file, line: line)
    }

    private func top(of offset: Int, _ h: EditorHarness) -> CGFloat {
        let at = h.view.position(from: h.view.beginningOfDocument, offset: offset)!
        return h.view.caretRect(for: at).minY - h.view.contentOffset.y - h.view.adjustedContentInset.top
    }

    func testTheSlicesEndAsTheWholeNoteStyled() {
        let h = open()
        defer { h.tearDown() }
        h.fill()
        assertStyledWhole(h, "opened")
        XCTAssertEqual(h.text, Self.long)
    }

    func testThePageIsAsTallAsItsTextOnceFilled() {
        let h = open()
        defer { h.tearDown() }
        h.fill()
        let height = h.view.contentSize.height
        let layout = h.view.textLayoutManager!
        layout.ensureLayout(for: layout.documentRange)
        var end: CGFloat = 0
        layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { last in
            end = last.layoutFragmentFrame.minY + NoteTextView.bottom(of: last)
            return false
        }
        let whole = end + h.view.textContainerInset.top + h.view.textContainerInset.bottom
        XCTAssertEqual(height, whole, accuracy: 4)
    }

    func testThePageHoldsItsHeightWhileScrolling() {
        let h = open()
        defer { h.tearDown() }
        h.fill()
        let height = h.view.contentSize.height
        for step in [CGFloat(90), -90] {
            for _ in 0..<150 {
                h.view.contentOffset.y = max(-h.view.adjustedContentInset.top, h.view.contentOffset.y + step)
                h.view.layoutIfNeeded()
                XCTAssertEqual(h.view.contentSize.height, height, accuracy: 2, "at \(h.view.contentOffset.y)")
            }
        }
    }

    /// A fling as the note opens: every frame it stops on is drawn in full,
    /// and the scroll goes where the finger sent it.
    func testScrollingBeforeTheSlicesFinish() {
        let h = open()
        defer { h.tearDown() }
        for _ in 0..<60 {
            let y = h.view.contentOffset.y + 700
            h.view.contentOffset.y = y
            h.view.layoutIfNeeded()
            XCTAssertEqual(h.view.contentOffset.y, y, accuracy: 1)
            assertShownIsStyled(h)
        }
        h.fill()
        assertStyledWhole(h, "scrolled")
    }

    func testTypingBeforeTheSlicesFinish() {
        let h = open()
        defer { h.tearDown() }
        let at = (Self.long as NSString).range(of: "needle3.").location
        h.caret(at)
        h.type("**typed** ")
        h.ret()
        h.type("- [ ] new")
        h.backspace(2)
        let expected = (Self.long as NSString).replacingCharacters(in: NSRange(location: at, length: 0), with: "**typed** \n- [ ] n")
        XCTAssertEqual(h.text, expected)
        h.save()
        XCTAssertEqual(h.file, expected, "the save holds the whole text")
        h.fill()
        assertStyledWhole(h, "typed early")
    }

    /// The first words under a saved post, typed on it or on the line below,
    /// are styled with their neighbours: no key after them pays for the page.
    func testWordsUnderAPostLeaveNothingForTheNextKey() throws {
        let post = "- **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > Words of the post.\n  > ### A heading\n"
        for selected in [true, false] {
            let h = EditorHarness(raw: "A line above.\n\n" + post + "\n" + post + "\n- [ ] A task\n", selection: NSRange(location: 3, length: 0))
            defer { h.tearDown() }
            let first = try XCTUnwrap(PostBlock.at((h.text as NSString).range(of: "- **Ada").location, in: h.text as NSString))
            let before = h.text
            if selected { h.select(first.range) } else { h.caret(NSMaxRange(first.range) + 1) }
            h.type("H")
            XCTAssertFalse(h.coordinator.styler.needsFullRestyle, "the next key styles its line alone")
            h.type("i there")
            XCTAssertTrue(h.text.contains("\nHi there\n"), h.text)
            assertStyledWhole(h, selected ? "typed on the post" : "typed under it")
            let typed = h.text
            while h.view.undoManager?.canUndo == true { h.undo() }
            XCTAssertEqual(h.text, before, "Undo takes all of it back")
            while h.view.undoManager?.canRedo == true { h.redo() }
            XCTAssertEqual(h.text, typed, "and Redo brings it back")
        }
    }

    func testUndoAfterTypingEarly() {
        let h = open()
        defer { h.tearDown() }
        h.caret((Self.long as NSString).range(of: "needle2.").location)
        h.ret()
        h.undo()
        XCTAssertEqual(h.text, Self.long)
        h.fill()
        assertStyledWhole(h, "undone")
    }

    /// A key far down a filled note leaves every line above the caret's still.
    func testTypingFarDownHoldsThePageStill() {
        let h = open()
        defer { h.tearDown() }
        h.fill()
        let at = (Self.long as NSString).range(of: "needle120.").location
        h.caret(at)
        h.view.scrollRangeToVisible(NSRange(location: at, length: 0))
        h.view.layoutIfNeeded()
        EditorHarness.spin(0.4)
        let heading = (Self.long as NSString).range(of: "### Detail 120").location
        let before = top(of: heading, h)
        XCTAssertTrue((0..<h.view.bounds.height).contains(top(of: at, h)), "the caret's line is on screen")
        for _ in 0..<30 {
            h.key("a")
            h.view.layoutIfNeeded()
            XCTAssertEqual(top(of: heading, h), before, accuracy: 1)
        }
    }

    func testAJumpToAFarHeadingRightAfterOpening() {
        let h = open()
        defer { h.tearDown() }
        let heading = (Self.long as NSString).range(of: "### Detail 130").location
        h.view.reveal(heading)
        EditorHarness.spin(0.7)
        h.view.layoutIfNeeded()
        XCTAssertEqual(top(of: heading, h), Tokens.space4, accuracy: 12, "the heading sits near the top")
        assertShownIsStyled(h)
        h.fill()
        XCTAssertEqual(top(of: heading, h), Tokens.space4, accuracy: 12, "and stays there as the rest fills in")
        assertStyledWhole(h, "jumped")
    }

    /// A live page, a search and a link open a note on a line of it. A screen
    /// away, the way there was a smooth scroll that the links under the text,
    /// arriving just then, stopped short: the line stayed under the tab bar.
    func testANoteOpenedOnItsLastLineShowsIt() {
        let text = "# A call\n\n" + String(repeating: "We looked at the numbers.\n\n", count: 30) + "Nadia asked for the plan.\n"
        let line = (text as NSString).range(of: "Nadia").location
        let h = EditorHarness(raw: text, selection: NSRange(), page: true, at: .offset(line))
        defer { h.tearDown() }
        EditorHarness.spin(1)
        h.view.layoutIfNeeded()
        let shown = top(of: line, h), page = h.view.bounds.height - h.view.adjustedContentInset.top
        XCTAssertTrue((0..<page - 100).contains(shown), "the line is at \(shown) of \(page)")
    }

    /// A quoted line of a day that is open already: the day goes to it.
    func testAnOpenNoteGoesToTheLineItIsAskedFor() {
        let text = "# A call\n\n" + String(repeating: "We looked at the numbers.\n\n", count: 60) + "Nadia asked for the plan.\n"
        let line = (text as NSString).range(of: "Nadia").location
        let h = EditorHarness(raw: text, selection: NSRange(), page: true)
        defer { h.tearDown() }
        EditorHarness.spin(1)
        XCTAssertGreaterThan(top(of: line, h), h.view.bounds.height, "the line starts off the screen")
        IntentInbox.shared.anchor = NoteAnchor(path: h.path, spot: .offset(line))
        NotificationCenter.default.post(name: .koreLand, object: "notes/Another.md")
        EditorHarness.spin(0.2)
        XCTAssertNotNil(IntentInbox.shared.anchor, "another note's call is not for this page")
        NotificationCenter.default.post(name: .koreLand, object: h.path)
        EditorHarness.spin(1)
        h.view.layoutIfNeeded()
        XCTAssertNil(IntentInbox.shared.anchor)
        let shown = top(of: line, h), page = h.view.bounds.height - h.view.adjustedContentInset.top
        XCTAssertTrue((0..<page).contains(shown), "the line is at \(shown) of \(page)")
    }

    /// The page holds where a jump landed only until the next touch: a block
    /// dragged to the edge scrolls the page by `contentOffset`.
    /// Measured on the text: the offset itself also shifts when the lines
    /// above the screen get their true heights.
    func testATouchAfterAJumpLetsThePageGo() {
        let h = open()
        defer { h.tearDown() }
        let heading = (Self.long as NSString).range(of: "### Detail 130").location
        h.view.reveal(heading)
        h.fill()
        let landed = top(of: heading, h)
        _ = h.view.hitTest(CGPoint(x: 200, y: h.view.contentOffset.y + 300), with: TouchEvent())
        h.view.contentOffset.y -= 200
        h.view.setNeedsLayout()
        h.view.layoutIfNeeded()
        XCTAssertEqual(top(of: heading, h), landed + 200, accuracy: 12)
    }

    /// The caret put low in a long note, far from the line it was on, leaves
    /// the text where it is: that line is styled again far above the screen.
    func testTheCaretLeavesALongNoteWhereItIs() throws {
        var lines = ["# A growing log"]
        for section in 1...24 {
            lines.append("## Watch \(section)")
            for item in 1...8 {
                let tides = String(repeating: ", tide after tide past the old sea wall", count: section * item % 19)
                lines.append("- Item \(section).\(item) of the harbour log\(tides).")
            }
        }
        let text = lines.joined(separator: "\n\n")
        for isFull in [true, false] {
            let h = EditorHarness(raw: text, selection: (text as NSString).range(of: "Item 1.2"))
            defer { h.tearDown() }
            h.view.selectedRange.length = 0
            if isFull { h.fill() }
            for section in [9, 15, 21, 12, 18, 5] {
                let line = (text as NSString).range(of: "Item \(section).2 ").location
                h.view.setContentOffset(h.view.contentOffset, animated: false)
                h.view.contentOffset.y += top(of: line, h) - 250
                EditorHarness.spin(0.5)
                h.view.layoutIfNeeded()
                let before = top(of: line, h)
                h.view.selectedRange = NSRange(location: line + 3, length: 0)
                EditorHarness.spin(0.5)
                h.view.layoutIfNeeded()
                print("[e2e] full \(isFull), section \(section): the line at \(before), then \(top(of: line, h)), the page at \(h.view.contentOffset.y)")
                XCTAssertTrue((50..<700).contains(before), "section \(section): the line is in sight, at \(before)")
                XCTAssertEqual(top(of: line, h), before, accuracy: 2, "full \(isFull), section \(section): the text stays")
            }
        }
    }

    func testEveryJumpLandsOnItsMatch() {
        let h = open()
        defer { h.tearDown() }
        for n in [140, 3, 90, 149, 40] {
            let match = (Self.long as NSString).range(of: "needle\(n).")
            h.view.scrollRangeToVisible(match)
            // The page fills in behind the jump; on a busy Mac that takes
            // longer than half a second, so it gets up to two to settle.
            for _ in 0..<4 {
                EditorHarness.spin(0.5)
                h.view.layoutIfNeeded()
                if (-1..<h.view.bounds.height).contains(top(of: match.location, h)) { break }
            }
            XCTAssertTrue((-1..<h.view.bounds.height).contains(top(of: match.location, h)), "needle\(n) at \(top(of: match.location, h))")
            assertShownIsStyled(h)
        }
    }

    /// With about a fifth of the note still to style, TextKit places the
    /// text above a far jump again once it has landed, and UIKit moves the
    /// page by thousands of points: the line found comes back.
    func testAFindInANoteStillFillingKeepsItsLine() {
        func at(_ n: Int) -> NSRange { (Self.long as NSString).range(of: "needle\(n).") }
        for round in 0..<24 {
            let h = open()
            h.view.scrollRangeToVisible(at(140)); EditorHarness.spin(0.05); h.view.layoutIfNeeded()
            h.view.scrollRangeToVisible(at(3)); EditorHarness.spin(0.02); h.view.layoutIfNeeded()
            let limit = Date().addingTimeInterval(3)
            while h.coordinator.styler.pending.count > 22_000 + round * 110, Date() < limit { EditorHarness.spin(0.017) }
            let match = at(90)
            h.view.scrollRangeToVisible(match)
            let landed = top(of: match.location, h)
            EditorHarness.spin(0.35)
            h.view.layoutIfNeeded()
            for _ in 0..<15 where abs(top(of: match.location, h) - landed) > 12 {
                EditorHarness.spin(0.1)
                h.view.layoutIfNeeded()
            }
            XCTAssertEqual(top(of: match.location, h), landed, accuracy: 12, "round \(round)")
            // A note gone from the screen fills in no more: the next one has every frame.
            h.view.fill?.isActive = false
            h.tearDown()
        }
    }

    /// Find leaves out matches inside hidden syntax, which only styled text knows.
    func testFindReadsTheWholeNote() {
        let h = open()
        defer { h.tearDown() }
        let finder = NoteFinder(view: h.view)
        XCTAssertEqual(finder.matches("needle", options: UITextSearchOptions()).count, 150)
        XCTAssertTrue(finder.matches("**", options: UITextSearchOptions()).isEmpty)
    }

    /// The fields and the links settle after the first frame: the text is
    /// already where they leave it.
    func testTheTextHoldsStillOnceOpen() throws {
        let h = EditorHarness(raw: "---\ntype: note\nstatus: open\ntags: [work]\n---\n# A page\n\nWords.\n", selection: NSRange(location: 0, length: 0), page: true)
        defer { h.tearDown() }
        let words = (h.text as NSString).range(of: "Words").location
        let place = try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: words))
        let opened = h.view.caretRect(for: place).minY
        EditorHarness.spin(1)
        XCTAssertEqual(h.view.caretRect(for: place).minY, opened, accuracy: 0.5)
    }

    /// Another device wrote above what is being read: the same line stays put.
    func testAReloadKeepsTheLineBeingRead() {
        let h = open()
        defer { h.tearDown() }
        h.fill()
        _ = h.view.resignFirstResponder()
        let line = (Self.long as NSString).range(of: "### Detail 80").location
        h.view.reveal(line)
        EditorHarness.spin(0.7)
        let before = top(of: line, h)
        let added = "Added above.\n\n"
        h.diskChange(Self.long.replacingOccurrences(of: "# A long note\n\n", with: "# A long note\n\n" + added))
        h.view.layoutIfNeeded()
        XCTAssertEqual(top(of: line + (added as NSString).length, h), before, accuracy: 2)
        h.fill()
        assertStyledWhole(h, "reloaded")
    }

    func testFoldingASectionOfALongNote() {
        let h = open()
        defer { h.tearDown() }
        h.coordinator.styler.folded = ["2:Part 1:0"]
        h.view.textStorage.beginEditing()
        h.coordinator.styler.restyleAll(h.view.textStorage)
        h.view.textStorage.endEditing()
        h.view.layoutIfNeeded()
        assertShownIsStyled(h)
        h.fill()
        assertStyledWhole(h, "folded")
    }

    /// Japanese or dictation: nothing restyles the text around words still
    /// being composed, and the rest fills in once they are committed.
    func testComposingWaits() {
        let h = open()
        defer { h.tearDown() }
        h.caret((Self.long as NSString).range(of: "needle1.").location)
        _ = h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: "に")
        h.view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        let waiting = h.coordinator.styler.pending
        EditorHarness.spin(0.2)
        XCTAssertNotNil(h.view.markedTextRange)
        XCTAssertEqual(h.coordinator.styler.pending, waiting)
        h.view.unmarkText()
        h.coordinator.textViewDidChange(h.view)
        h.fill()
        XCTAssertTrue(h.text.contains("にneedle1."))
        assertStyledWhole(h, "composed")
    }

    func testInactiveTabPausesAndResumes() {
        let h = open()
        defer { h.tearDown() }
        h.view.fill?.isActive = false
        let waiting = h.coordinator.styler.pending
        XCTAssertFalse(waiting.isEmpty)
        EditorHarness.spin(0.2)
        XCTAssertEqual(h.coordinator.styler.pending, waiting)
        h.view.fill?.isActive = true
        h.fill()
        XCTAssertEqual(h.text, Self.long)
    }

    // MARK: Heights

    /// The rows stay the text's own paragraphs through any run of edits.
    func testHeightsFollowEdits() {
        let text = NSMutableString(string: "one\ntwo\n\nthree\n")
        var heights = PageHeights()
        heights.guess = { CGFloat($0) }
        heights.reset(text)
        var random = SystemRandomNumberGenerator()
        for step in 0..<3000 {
            let at = Int.random(in: 0...text.length, using: &random)
            let old = NSRange(location: at, length: Int.random(in: 0...min(9, text.length - at), using: &random))
            let new = ["", "a", "\n", "\n\n", "word", "a\nb", "\nlong line\n", "x\n"].randomElement(using: &random)!
            text.replaceCharacters(in: old, with: new)
            let length = (new as NSString).length
            heights.edited(NSRange(location: at, length: length), delta: length - old.length, in: text)
            var fresh = PageHeights()
            fresh.guess = { CGFloat($0) }
            fresh.reset(text)
            XCTAssertEqual(heights.rows.map(\.length), fresh.rows.map(\.length), "step \(step)")
            XCTAssertEqual(heights.length, text.length)
            if heights.rows.map(\.length) != fresh.rows.map(\.length) { return }
        }
    }

    /// What waits under the screen is found from the note's end, only when the
    /// end is near.
    func testTheEndsUnmeasuredParagraphs() {
        let text = "one\ntwo\n\nthree\n\n" as NSString
        var heights = PageHeights()
        heights.reset(text)
        heights.measured(0..<5, [1, 1, 1, 1, 1])
        XCTAssertNil(heights.unmeasured(after: 0, within: 100), "all measured")
        heights.restyled(NSRange(location: 4, length: 1))
        heights.restyled(NSRange(location: 9, length: 1))
        XCTAssertEqual(heights.unmeasured(after: 0, within: 100)?.rows, 1..<4)
        XCTAssertEqual(heights.unmeasured(after: 0, within: 100)?.characters, NSRange(location: 4, length: 11))
        XCTAssertEqual(heights.unmeasured(after: 5, within: 100)?.characters, NSRange(location: 9, length: 6), "a paragraph the screen shows part of is not under it")
        XCTAssertNil(heights.unmeasured(after: 15, within: 100), "none under the last paragraph measured")
        XCTAssertNil(heights.unmeasured(after: 0, within: 10), "the end is too far on")
        heights.measured(1..<4, [2, 2, 2])
        XCTAssertFalse(heights.hasUnmeasured)
        XCTAssertEqual(heights.total, 8)
    }

    func testAChangeTouchesOnlyItsLines() {
        for (old, new) in [("a\nb\nc\n", "a\nB\nc\n"), ("a\nb\n", "a\nb\nc\n"), ("a\na\na\n", "a\na\n"), ("", "x"), ("x", ""), ("é\n🙂\n", "é\n🙃\n"), ("a", "a\n"), ("same", "same")] {
            let change = TextChange(from: old, to: new)
            XCTAssertEqual((old as NSString).replacingCharacters(in: change.range, with: change.string), new)
        }
        XCTAssertEqual(TextChange(from: "a\nb\nc\n", to: "a\nB\nc\n").range, NSRange(location: 2, length: 2))
        XCTAssertEqual(TextChange(from: "b\nc\n", to: "a\nb\nc\n").moved(2), 4)
    }
}
