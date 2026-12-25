import XCTest
@testable import Kore_Native

/// A long day selected whole: it stays lit from edge to edge of the screen
/// wherever the page scrolls, and Indent moves every item of it.
@MainActor
final class LongSelectionTests: XCTestCase {
    /// A day of 60 paragraphs and 120 items, one in two with an item under it.
    private static let day = (1...60).map { part in
        "Paragraph \(part): the day goes on, with a line long enough to wrap on a phone and keep the page tall.\n\n"
            + "- item \(part), with words enough to wrap on the narrow page of a phone\n  - under item \(part)\n- [ ] task \(part)\n"
    }.joined(separator: "\n") + "\nThe last words of the day.\n"

    private static let indented = day.components(separatedBy: "\n")
        .map { BlockModel.isItem($0) ? "  " + $0 : $0 }.joined(separator: "\n")

    // MARK: Lit while it scrolls

    func testEverythingSelectedStaysLitWhileThePageScrolls() {
        for path in ["daily/2026-12-25.md", "notes/Long.md"] {
            let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: path)
            defer { h.tearDown() }
            h.view.selectAll(nil)
            EditorHarness.spin(0.3)
            let whole = NSRange(location: 0, length: h.view.textStorage.length)
            XCTAssertEqual(h.view.selectedRange, whole, "\(path): everything is selected")
            assertLit(h.view, "\(path): before the scroll")
            for (name, page) in [("down", 1.0), ("back up", -1.0)] {
                for step in 1...16 {
                    scroll(h.view, by: page * 300)
                    XCTAssertEqual(h.view.selectedRange, whole, "\(path): \(name) \(step), still everything")
                    assertLit(h.view, "\(path): \(name) \(step)")
                }
            }
        }
    }

    private func scroll(_ view: NoteTextView, by distance: CGFloat) {
        let top = -view.adjustedContentInset.top, foot = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        // As a finger does it: in small steps, a frame each.
        for _ in 0..<6 {
            view.contentOffset.y = min(max(view.contentOffset.y + distance / 6, top), max(top, foot))
            EditorHarness.spin(0.016)
        }
        EditorHarness.spin(0.05)
    }

    /// Every line of words on screen is under the tint UIKit draws.
    private func assertLit(_ view: NoteTextView, _ step: String) {
        guard let highlight = GlyphInk.selectionDisplay(in: view)?.highlightView, let layout = view.textLayoutManager else { return XCTFail("\(step): no tint") }
        let lit = highlight.selectionRects.map { highlight.convert($0.rect, to: view) }.filter { $0.width > 1 }
        let screen = view.bounds.inset(by: view.adjustedContentInset)
        var lines: [CGFloat] = []
        layout.enumerateTextLayoutFragments(from: layout.textViewportLayoutController.viewportRange?.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
            for line in fragment.textLineFragments where line.characterRange.length > 1 && line.typographicBounds.height > 8 {
                let y = frame.minY + line.typographicBounds.midY
                if screen.minY < y, y < screen.maxY { lines.append(y) }
            }
            return frame.minY < screen.maxY
        }
        let dark = lines.filter { y in !lit.contains { $0.minY <= y && y <= $0.maxY } }
        XCTAssertGreaterThan(lines.count, 5, "\(step): the screen has words")
        XCTAssertTrue(dark.isEmpty, "\(step): \(dark.count) of \(lines.count) lines on screen \(screen.minY)...\(screen.maxY) are not lit; "
            + "\(lit.count) rects from \(lit.map(\.minY).min() ?? 0) to \(lit.map(\.maxY).max() ?? 0), the tint's view \(highlight.convert(highlight.bounds, to: view)), page \(view.contentSize.height)")
    }

    // MARK: Indent

    func testIndentMovesEverythingSelected() {
        let ways: [(String, (EditorHarness) -> Void)] = [("the bar", { $0.bar(.indent) }), ("⌘]", { $0.command(.indent) }), ("Tab", { $0.tab() })]
        for (name, indent) in ways {
            let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-25.md")
            defer { h.tearDown() }
            h.view.selectAll(nil)
            EditorHarness.spin(0.05)
            indent(h)
            XCTAssertTrue(h.text == Self.indented, "\(name): \(moved(h)) of 180 items moved")
            XCTAssertGreaterThanOrEqual(h.view.selectedRange.length, h.view.textStorage.length - 1, "\(name): everything stays selected")
            h.undo()
            XCTAssertTrue(h.text == Self.day, "\(name): one Undo takes it all back")
        }
    }

    func testOutdentTakesEverythingSelectedBack() {
        let h = EditorHarness(raw: Self.indented, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.view.selectAll(nil)
        h.bar(.outdent)
        XCTAssertTrue(h.text == Self.day, "\(moved(h)) items are still in")
    }

    /// Read in the middle of the day, it is still there after the step in.
    func testIndentKeepsThePageWhereItIsRead() throws {
        let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-25.md")
        defer { h.tearDown() }
        h.view.selectAll(nil)
        for _ in 0..<6 { scroll(h.view, by: 600) }
        let before = try XCTUnwrap(h.view.place()), text = h.text as NSString
        h.bar(.indent)
        EditorHarness.spin(0.3)
        let after = try XCTUnwrap(h.view.place())
        XCTAssertEqual(after.offset, text.lineStart(of: before.offset, in: h.text as NSString), "the same line is on top")
        XCTAssertEqual(after.y, before.y, accuracy: 2, "and where it was")
    }

    private func moved(_ h: EditorHarness) -> Int {
        zip(h.text.components(separatedBy: "\n"), Self.day.components(separatedBy: "\n")).filter { BlockModel.isItem($1) && $0 == "  " + $1 }.count
    }

    // MARK: The bar

    func testTheBarIndentsWhenSeveralLinesAreSelected() throws {
        let h = EditorHarness("Words\n- a\n- b|")
        defer { h.tearDown() }
        h.select(NSRange(location: 8, length: 1))
        EditorHarness.spin(0.3)
        XCTAssertTrue(try button("indent", h).isHidden, "inside a line the bar has the format tools alone")
        h.view.selectAll(nil)
        EditorHarness.spin(0.3)
        XCTAssertFalse(try button("bold", h).isHidden, "the format tools stay")
        XCTAssertFalse(try button("indent", h).isHidden, "Indent is there over several lines")
        XCTAssertFalse(try button("outdent", h).isHidden, "and Outdent")
        XCTAssertTrue(try button("indent", h).isEnabled, "the items under the words can move")
        XCTAssertFalse(try button("outdent", h).isEnabled, "none is nested yet")
        try button("indent", h).sendActions(for: .primaryActionTriggered)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.text, "Words\n  - a\n  - b")
        XCTAssertTrue(try button("outdent", h).isEnabled, "nested now")
        h.caret(0)
        EditorHarness.spin(0.3)
        XCTAssertTrue(try button("bold", h).isHidden, "a caret has the line tools")
        XCTAssertFalse(try button("indent", h).isHidden)
        h.select(NSRange(location: 0, length: 5))
        EditorHarness.spin(0.3)
        XCTAssertTrue(try button("indent", h).isHidden, "words of one line have no Indent")
    }

    private func button(_ name: String, _ h: EditorHarness) throws -> UIButton {
        func search(_ node: UIView) -> UIButton? {
            if let found = node as? UIButton, found.accessibilityIdentifier == "format-\(name)" { return found }
            return node.subviews.lazy.compactMap(search).first
        }
        return try XCTUnwrap(h.coordinator.bar.flatMap(search), "the bar has \(name)")
    }
}
