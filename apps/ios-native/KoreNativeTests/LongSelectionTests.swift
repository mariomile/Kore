import XCTest
@testable import Kore_Native

/// A long day selected whole, as words (Select All) or as blocks: it stays selected wherever the page scrolls, and Indent moves
/// every item of it.
@MainActor
final class LongSelectionTests: XCTestCase {
    /// A day of 60 paragraphs and 120 items, one in two with an item under it.
    private static let day = (1...60).map { part in
        "Paragraph \(part): the day goes on, with a line long enough to wrap on a phone and keep the page tall.\n\n"
            + "- item \(part), with words enough to wrap on the narrow page of a phone\n  - under item \(part)\n- [ ] task \(part)\n"
    }.joined(separator: "\n") + "\nThe last words of the day.\n"

    private static let indented = day.components(separatedBy: "\n")
        .map { BlockModel.isItem($0) ? "  " + $0 : $0 }.joined(separator: "\n")

    private func selectWords(_ h: EditorHarness) {
        h.view.selectedRange = NSRange(location: 0, length: h.view.textStorage.length)
    }

    // MARK: Lit while it scrolls

    /// In the app's own scene: a window outside of it is never on screen, and
    /// UIKit draws the selection there once.
    func testEverythingSelectedStaysLitWhileThePageScrolls() throws {
        let scene = try EditorHarness.scene()
        for path in Array(repeating: "daily/2026-12-25.md", count: 10) + ["notes/Long.md"] {
            let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: path)
            defer { h.tearDown() }
            h.window.windowScene = scene
            h.window.makeKeyAndVisible()
            XCTAssertTrue(h.view.becomeFirstResponder() && h.view.isFirstResponder, "\(path): the note has the keyboard")
            h.select(NSRange(location: 0, length: h.view.textStorage.length))
            EditorHarness.spin(0.5)
            let whole = NSRange(location: 0, length: h.view.textStorage.length)
            XCTAssertEqual(h.view.selectedRange, whole, "\(path): everything is selected")
            waitForTint(h.view)
            let taker = KeyboardTaker(of: h.view)
            assertLit(h.view, "\(path): before the scroll")
            for (name, page) in [("down", 1.0), ("back up", -1.0)] {
                for step in 1...16 {
                    scroll(h.view, by: page * 300)
                    // Without the keyboard UIKit no longer draws the selection.
                    guard h.view.isFirstResponder else { return XCTFail("\(path): \(name) \(step), at \(h.view.contentOffset.y): the keyboard was taken away by \(taker.name)") }
                    XCTAssertEqual(h.view.selectedRange, whole, "\(path): \(name) \(step), still everything")
                    assertLit(h.view, "\(path): \(name) \(step)")
                }
            }
        }
    }

    /// Who took the keyboard from the note, once it is gone.
    private final class KeyboardTaker: NSObject {
        private(set) var name = "nobody the note heard of"

        init(of view: UITextView) {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(taken), name: UITextView.textDidEndEditingNotification, object: view)
        }

        @objc private func taken() {
            name = Thread.callStackSymbols.dropFirst().prefix(40)
                .map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).prefix(2).joined(separator: " ") }
                .joined(separator: " < ")
        }
    }

    /// On a slow Mac the first turn of the run loop alone, which styles the
    /// day, outlasts half a second. Nothing here lays the page out: a tint
    /// that needs a scroll to come is a fault.
    private func waitForTint(_ view: NoteTextView) {
        let deadline = Date.now + 10
        while Date.now < deadline, GlyphInk.selectionDisplay(in: view)?.highlightView.selectionRects.isEmpty != false { EditorHarness.spin(0.05) }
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
        layout.enumerateTextLayoutFragments(from: layout.textViewportLayoutController.viewportRange?.location, options: [.ensuresLayout]) { fragment in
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
            + "\(lit.count) rects from \(lit.map(\.minY).min() ?? 0) to \(lit.map(\.maxY).max() ?? 0), the tint's view \(highlight.convert(highlight.bounds, to: view)), page \(view.contentSize.height), focus \(view.isFirstResponder), part \(view.selectionDisplay.part(of: view.selectedRange)), shown \(view.textOnScreen(around: 0) ?? NSRange())")
    }

    // MARK: Indent

    func testIndentMovesEverythingSelected() {
        let ways: [(String, (EditorHarness) -> Void)] = [("the bar", { $0.bar(.indent) }), ("⌘]", { $0.command(.indent) }), ("Tab", { $0.tab() })]
        for (name, indent) in ways {
            let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-25.md")
            defer { h.tearDown() }
            selectWords(h)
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
        selectWords(h)
        h.bar(.outdent)
        XCTAssertTrue(h.text == Self.day, "\(moved(h)) items are still in")
    }

    /// Every block selected: each step moves them all, and one Undo takes a
    /// step back.
    func testEveryBlockIndentsAndComesBack() throws {
        let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-25.md")
        defer { h.tearDown() }
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        selector.selectEveryBlock()
        EditorHarness.spin(0.5)
        let all = selector.starts.count
        XCTAssertEqual(all, 181, "60 paragraphs, 120 items and the last words")
        XCTAssertTrue(BlockSelectionModel.shared.state.canIndent)
        XCTAssertTrue(BlockSelectionModel.shared.state.canOutdent, "the items under the others can come out")
        selector.indent(1)
        EditorHarness.spin(0.1)
        XCTAssertTrue(h.text == Self.indented, "\(moved(h)) of 180 items moved")
        XCTAssertTrue(BlockSelectionModel.shared.state.canIndent, "and can again")
        selector.indent(-1)
        EditorHarness.spin(0.1)
        XCTAssertTrue(h.text == Self.day, "\(moved(h)) items are still in")
        XCTAssertEqual(selector.starts.count, all, "every block is still selected")
        selector.clear()
        h.undo()
        XCTAssertTrue(h.text == Self.indented, "one Undo takes a step back")
    }

    /// Read in the middle of the day, it is still there after the step in, and
    /// once the lines above have their new heights. As soon as the note opens,
    /// and in a note read for a while, with all its lines laid out by then.
    func testIndentKeepsThePageWhereItIsRead() throws {
        for isFilled in [false, true] {
            let h = EditorHarness(raw: Self.day, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-25.md")
            defer { h.tearDown() }
            if isFilled { h.fill() }
            selectWords(h)
            for _ in 0..<6 { scroll(h.view, by: 600) }
            if isFilled { h.fill() }
            let before = try XCTUnwrap(h.view.place()), line = (h.text as NSString).lineIndex(at: before.offset)
            h.bar(.indent)
            let moments: [(String, () -> Void)] = [("at once", { EditorHarness.spin(0.3) }), ("once the page is filled in", { h.fill() })]
            for (moment, wait) in moments {
                wait()
                let after = try XCTUnwrap(h.view.place()), name = "\(isFilled ? "read for a while" : "just opened"), \(moment)"
                XCTAssertEqual((h.text as NSString).lineIndex(at: after.offset), line, "\(name): the same line is on top, \(before) then \(after)")
                XCTAssertEqual(after.y, before.y, accuracy: 2, "\(name): and where it was")
            }
        }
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
        selectWords(h)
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
