import XCTest
@testable import Kore_Native

/// Pages inside a note, made and opened. A page, a card or a saved post on the
/// note's first line keeps its room, as one further down does: TextKit drops the space before a note's first
/// paragraph: the next line was drawn over the card and no tap reached it.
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
        h.coordinator.makePage(at: 0)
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
        h.coordinator.makePage(at: 0)
        let deadline = Date().addingTimeInterval(5)
        while !h.file.contains("- One ^page-"), Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertTrue(h.file.contains("- One ^page-"), h.file)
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
