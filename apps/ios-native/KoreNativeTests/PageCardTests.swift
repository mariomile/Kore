import XCTest
@testable import Kore_Native

/// Pages inside a note, made and opened. A page, a card or a saved post on the
/// note's first line keeps its room, as one further down does: TextKit drops
/// the space before a first paragraph, so the next line was drawn over the
/// card and no tap reached it.
@MainActor
final class PageCardTests: XCTestCase {
    /// The fragment of the paragraph at `offset`, laid out.
    private func fragment(_ h: EditorHarness, at offset: Int) throws -> NSTextLayoutFragment {
        let layout = try XCTUnwrap(h.view.textLayoutManager)
        let content = try XCTUnwrap(layout.textContentManager)
        layout.ensureLayout(for: content.documentRange)
        let place = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: offset))
        return try XCTUnwrap(layout.textLayoutFragment(for: place))
    }

    /// The card's frame in the text container.
    private func card(_ h: EditorHarness, at offset: Int) throws -> CGRect {
        let fragment = try XCTUnwrap(try fragment(h, at: offset) as? MarkerFragment)
        let origin = fragment.layoutFragmentFrame.origin
        return try XCTUnwrap(fragment.blockFrame).offsetBy(dx: origin.x, dy: origin.y)
    }

    private func words(_ h: EditorHarness, at offset: Int) throws -> CGRect {
        let fragment = try fragment(h, at: offset)
        let origin = fragment.layoutFragmentFrame.origin
        return try XCTUnwrap(fragment.textLineFragments.first).typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The day's one bullet turned into a page, an empty bullet under it.
    func testAPageThatOpensTheDayOpensWithATap() throws {
        let h = EditorHarness("- Read this article and ask me about it\n- |", path: "daily/2026-01-05.md")
        defer { h.tearDown() }
        h.coordinator.makePage(of: [h.coordinator.blockRange(at: 0)])
        XCTAssertTrue(h.text.hasPrefix("- Read this article and ask me about it ^page-"), "the words stay in the note")
        let next = (h.text as NSString).range(of: "\n").location + 1
        h.caret(next + 2)

        let card = try card(h, at: 0)
        XCTAssertGreaterThanOrEqual(try words(h, at: next).minY, card.maxY, "the bullet under the page stays under its card")
        let inset = h.view.textContainerInset
        for y in [card.minY + 4, card.maxY - 4] {
            XCTAssertEqual(h.coordinator.blockTap(at: CGPoint(x: card.midX + inset.left, y: y + inset.top), in: h.view)?.offset, 0, "a tap at \(y) of \(card)")
        }
        let hit = try XCTUnwrap(h.coordinator.blockTap(at: CGPoint(x: card.midX + inset.left, y: card.midY + inset.top), in: h.view))
        h.coordinator.openBlock(hit.tap, at: hit.offset, in: h.view)
        XCTAssertNotNil(h.view.zoomBar, "the page opens")
    }

    /// An open page's way back sits in the room kept for it, between the
    /// note's header and the page: it was drawn over the day's title.
    func testTheWayBackLeavesTheHeaderFree() throws {
        let h = EditorHarness("- One ^page-abc123\n- Two|", page: true)
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: 0)
        h.view.layoutIfNeeded()
        let header = try XCTUnwrap(h.view.header), bar = try XCTUnwrap(h.view.zoomBar)
        XCTAssertGreaterThan(header.frame.height, 0)
        XCTAssertGreaterThanOrEqual(bar.frame.minY, header.frame.maxY)
        XCTAssertLessThanOrEqual(bar.frame.maxY, h.view.textContainerInset.top)
    }

    /// Turn into: Page writes the note by itself: until the next key, the
    /// page was on screen and not in the file.
    func testTurnIntoPageIsSaved() {
        let h = EditorHarness("- One\n- Two|")
        defer { h.tearDown() }
        h.coordinator.makePage(of: [h.coordinator.blockRange(at: 0)])
        let deadline = Date().addingTimeInterval(5)
        while !h.file.contains("- One ^page-"), Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertTrue(h.file.contains("- One ^page-"), h.file)
    }

    private func range(_ h: EditorHarness, _ words: String) -> NSRange { (h.text as NSString).range(of: words) }

    /// The note with `words` selected as blocks, the page's id as `^page-ID`.
    private func selected(_ note: String, _ words: [String]) throws -> (EditorHarness, BlockSelector) {
        let h = EditorHarness(note, page: true), selector = try XCTUnwrap(h.coordinator.blockSelector)
        for word in words { selector.select(range(h, word).location) }
        return (h, selector)
    }

    private func plain(_ h: EditorHarness) -> String {
        h.text.replacingOccurrences(of: #"\^page-[a-z0-9]{6}"#, with: "^page-ID", options: .regularExpression)
    }

    /// Turn into: Page on several blocks: one page with the first heading's
    /// name and the others in it, on disk too; one Undo brings them back.
    func testSelectedBlocksGoIntoOnePageNamedAfterTheHeading() throws {
        let note = "Before\n\nRome first\n\n## Trip\n\n- Hotel\n  - Two nights\n\nAfter"
        let (h, selector) = try selected(note, ["Rome", "## Trip", "- Hotel"])
        defer { h.tearDown() }
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 3)
        selector.makePage()
        let made = "Before\n\n- Trip ^page-ID\n\n  Rome first\n\n  - Hotel\n    - Two nights\n\nAfter"
        XCTAssertEqual(plain(h).debugDescription, made.debugDescription)
        XCTAssertFalse(BlockSelectionModel.shared.active, "the page is made, nothing stays selected")
        let title = range(h, "- Trip")
        XCTAssertGreaterThan(try card(h, at: title.location).height, 0, "it shows as a card")
        for hidden in ["Rome first", "Two nights"] {
            XCTAssertLessThan((h.view.textStorage.attribute(.font, at: range(h, hidden).location, effectiveRange: nil) as? UIFont)?.pointSize ?? 99, 1, "\(hidden) is in the card")
        }
        h.coordinator.flush()
        XCTAssertEqual(h.file, h.text)
        h.undo()
        XCTAssertEqual(h.text.debugDescription, note.debugDescription, "one Undo")
    }

    /// A page turned into words leaves nothing of the page: no mark after its
    /// title, no lines set in under it.
    func testAPageTurnedIntoTextLeavesNothingOfThePage() throws {
        for (kind, words) in [(BlockKind.text, "Trip\n- Hotel\n\nAfter"), (.heading(2), "## Trip\n- Hotel\n\nAfter"), (.task, "- [ ] Trip\n  - Hotel\n\nAfter")] {
            let note = "- Trip ^page-ab12cd\n  - Hotel\n\nAfter"
            let (h, selector) = try selected(note, ["- Trip"])
            defer { h.tearDown() }
            selector.setKind(kind)
            XCTAssertEqual(h.text.debugDescription, words.debugDescription, "\(kind)")
            selector.clear()
            h.undo()
            XCTAssertEqual(h.text, note, "\(kind): one Undo")
        }
    }

    /// The open page turned into words: the note shows again, nothing hidden.
    func testAnOpenPageTurnedIntoTextShowsTheNote() throws {
        let h = EditorHarness("- Trip| ^page-ab12cd\n  - Hotel\n\nAfter", page: true)
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: 0)
        XCTAssertNotNil(h.view.zoomBar)
        h.caret(6)
        h.command(.makePage)
        XCTAssertEqual(h.text.debugDescription, "Trip\n- Hotel\n\nAfter".debugDescription)
        XCTAssertNil(h.view.zoomBar)
        XCTAssertNil(h.coordinator.styler.zoom)
    }

    /// The open page's title takes keys as a title (`OpenPage`): Backspace
    /// before its first letter left the mark on words, and Return at its end a
    /// bullet beside the page.
    func testTheOpenPagesTitleStaysATitleUnderTheKeys() {
        let note = "- Trip ^page-ab12cd\n  - Hotel\n\nAfter"
        let h = EditorHarness(note, page: true)
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: 0)
        h.caret(2)
        h.backspace()
        XCTAssertEqual(h.text.debugDescription, note.debugDescription)
        h.caret(6)
        h.ret()
        h.type("Rome")
        XCTAssertEqual(h.text.debugDescription, "- Trip ^page-ab12cd\n  - Rome\n  - Hotel\n\nAfter".debugDescription)
    }

    /// The note's own title, selected with the rest, stays the note's.
    func testANotesTitleGoesIntoNoPage() throws {
        let (h, selector) = try selected("# Italy\n\nPlans\n\n## Trip\n\nRome", ["# Italy", "Plans", "## Trip", "Rome"])
        defer { h.tearDown() }
        selector.makePage()
        XCTAssertEqual(plain(h).debugDescription, "# Italy\n\n- Trip ^page-ID\n\n  Plans\n\n  Rome\n".debugDescription)
    }

    /// The mark of a page never shows, on the caret's line either, and the
    /// caret has no place in it: a letter typed there broke it.
    func testAPagesMarkIsOutOfSightAndTheCaretStaysBeforeIt() {
        for lead in ["", "- "] {
            let h = EditorHarness("\(lead)Trip| ^page-ab12cd\nAfter")
            defer { h.tearDown() }
            let end = range(h, " ^page").location
            XCTAssertLessThan((h.view.textStorage.attribute(.font, at: end + 3, effectiveRange: nil) as? UIFont)?.pointSize ?? 99, 1, lead)
            h.caret(range(h, "\nAfter").location)
            XCTAssertEqual(h.view.selectedRange.location, end, "\(lead) the end of the line")
            h.right()
            XCTAssertEqual(h.view.selectedRange.location, range(h, "After").location, "\(lead) right goes on under it")
            h.left()
            XCTAssertEqual(h.view.selectedRange.location, end, "\(lead) left comes back to the words")
            h.type("s")
            XCTAssertEqual(h.text, "\(lead)Trips ^page-ab12cd\nAfter")
        }
    }

    private func isShown(_ h: EditorHarness, _ words: String) -> Bool {
        (h.view.textStorage.attribute(.font, at: range(h, words).location, effectiveRange: nil) as? UIFont)?.pointSize ?? 0 > 1
    }

    private func arrow(_ h: EditorHarness, _ title: String) throws -> MarkerFragment {
        try XCTUnwrap(try fragment(h, at: range(h, title).location) as? MarkerFragment)
    }

    /// The arrow opens a page where it is: its lines show under the title,
    /// which stays in its place; the file and Undo know nothing of it.
    func testTheArrowOpensAPageWhereItIs() throws {
        let note = "Before\n\n- Trip ^page-ab12cd\n  - Hotel\n  - Two\n    - Three ^page-ef34ab\n      - Four\n\nAfter|", path = "notes/\(UUID().uuidString).md"
        let h = EditorHarness(note, path: path, page: true)
        defer { h.tearDown(); FoldMemory.write([], for: path) }
        let title = range(h, "- Trip").location, before = h.text
        let closed = try card(h, at: title), words = try words(h, at: title)
        XCTAssertFalse(isShown(h, "Hotel"), "a page is born closed")
        XCTAssertGreaterThanOrEqual(try self.words(h, at: range(h, "After").location).minY, closed.maxY, "nothing over the card")

        let row = try arrow(h, "- Trip"), at = try XCTUnwrap(row.foldFrame)
        XCTAssertEqual(row.foldKey(at: CGPoint(x: at.midX + 21, y: at.midY + 21)), "page-ab12cd", "a finger's room around it")
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        XCTAssertTrue(isShown(h, "Hotel"))
        XCTAssertFalse(isShown(h, "Four"), "the page in it stays closed")
        XCTAssertEqual(try self.words(h, at: title), words, "the title stays where it was")
        XCTAssertGreaterThan(try self.words(h, at: range(h, "- Hotel").location).minY, words.maxY)
        XCTAssertEqual(try arrow(h, "- Trip").page?.closed, false)
        XCTAssertEqual(h.text, before)
        XCTAssertFalse(h.view.undoManager?.canUndo ?? false, "opening is no edit")

        let opened = try card(h, at: title), inset = h.view.textContainerInset
        let hit = try XCTUnwrap(h.coordinator.blockTap(at: CGPoint(x: opened.maxX - 12 + inset.left, y: opened.midY + inset.top), in: h.view))
        XCTAssertEqual(hit.tap, .page, "the rest of the title opens it full size")

        h.coordinator.toggleFold("page-ef34ab", in: h.view)
        XCTAssertTrue(isShown(h, "Four"), "a page in a page opens too")
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        XCTAssertFalse(isShown(h, "Four"))
        XCTAssertEqual(try card(h, at: title), closed)
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        XCTAssertTrue(isShown(h, "Four"), "the page in it was left open")
        XCTAssertEqual(FoldMemory.read(path), ["page-ab12cd", "page-ef34ab"], "as this device left them")
    }

    /// Closed with the caret in it, a page keeps the caret at the end of its title.
    func testAPageClosedAroundTheCaretKeepsItOnTheTitle() {
        let path = "notes/\(UUID().uuidString).md", h = EditorHarness("- Trip ^page-ab12cd\n  - Hotel\n\nAfter|", path: path, page: true)
        defer { h.tearDown(); FoldMemory.write([], for: path) }
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        h.caret(range(h, "Hotel").location + 2)
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 6, length: 0))
        XCTAssertFalse(isShown(h, "Hotel"))
        // It shows while the caret is in it; its arrow closes what shows.
        h.caret(range(h, "Hotel").location + 2)
        XCTAssertTrue(isShown(h, "Hotel"))
        h.coordinator.toggleFold("page-ab12cd", in: h.view)
        XCTAssertFalse(isShown(h, "Hotel"))
    }

    func testAnEmptyPageHasNoArrow() throws {
        let h = EditorHarness("- Trip ^page-ab12cd\n- ^page-ef34ab\n  - Hotel\n\nAfter|", page: true)
        defer { h.tearDown() }
        XCTAssertNil(try arrow(h, "- Trip").foldFrame, "nothing in it to open")
        let unnamed = try XCTUnwrap(try arrow(h, "- ^page").foldFrame)
        XCTAssertGreaterThan(unnamed.minX, 100, "after the words that stand for its name")
    }

    /// Written in where it is, a page's title says the new name at once, and
    /// what its lines say follows them.
    func testAClosedPageSaysWhatChangesInIt() throws {
        let h = EditorHarness("- Trip ^page-ab12cd\n  - Hotel\n\nAfter|", page: true)
        defer { h.tearDown() }
        h.view.edit(range(h, "Hotel"), "Two nights in a hotel")
        h.caret(range(h, "After").location)
        XCTAssertEqual(try arrow(h, "- Trip").page?.spoken?.value, "Two nights in a hotel")
    }

    /// Each takes the same room on the first line as further down.
    func testACardTakesTheSameRoomOnTheFirstLine() throws {
        let post = "- **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > Words of the post."
        for source in ["![[Somewhere]]", "![[assets/plan.zip]]", "```embed\n<b>widget</b>\n```", "- A page ^page-abc123\n  - its words", post] {
            let first = EditorHarness(source + "\n\nafter|")
            let lower = EditorHarness("before\n\n" + source + "\n\nafter|")
            defer { first.tearDown(); lower.tearDown() }
            func room(_ h: EditorHarness, from offset: Int) throws -> CGFloat {
                try words(h, at: (h.text as NSString).range(of: "after").location).minY - (try fragment(h, at: offset).layoutFragmentFrame.minY)
            }
            XCTAssertEqual(try room(first, from: 0), try room(lower, from: ("before\n\n" as NSString).length), accuracy: 1, source)
        }
    }
}
