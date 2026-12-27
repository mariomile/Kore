import XCTest
@testable import Kore_Native

/// Opening one block as its page: a tap on its bullet or number, on a day as
/// long as a real one, what the page then shows, and the hold menu of a block
/// longer than the screen.
@MainActor
final class BlockZoomTests: XCTestCase {
    private final class FakeTap: UITapGestureRecognizer {
        var point = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { point }
    }

    private final class Touch: UIEvent {
        override var type: UIEvent.EventType { .touches }
    }

    /// Eighty topics, each with lines nested under it.
    private static let day = (1...80).map { n in
        """
        - Topic \(n) of the weekly review, long enough to wrap onto a second line of the page
          - Detail \(n) with [[A linked note]]
            - Leaf \(n)
          - [ ] Task \(n)
        \(n). Step \(n)

        """
    }.joined()

    /// `text` in the page, read and not edited, scrolled `down` points.
    private func reading(_ text: String, down: CGFloat = 0) -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0), path: "daily/2026-12-24.md")
        _ = h.view.resignFirstResponder()
        h.view.setContentOffset(CGPoint(x: 0, y: down - h.view.adjustedContentInset.top), animated: false)
        settle(h)
        return h
    }

    /// The page as it is drawn on screen. TextKit finds every point at the
    /// note's end between a change of focus and the next touch.
    private func settle(_ h: EditorHarness) {
        EditorHarness.spin(0.2)
        h.view.layOutShown()
    }

    private func at(_ h: EditorHarness, _ words: String) -> Int { (h.text as NSString).range(of: words).location }

    /// Where the caret stands before `words`.
    private func rect(_ h: EditorHarness, _ words: String) -> CGRect {
        guard let position = h.view.position(from: h.view.beginningOfDocument, offset: at(h, words)) else { return .null }
        return h.view.caretRect(for: position)
    }

    private func isHidden(_ h: EditorHarness, _ words: String) -> Bool {
        let attributes = h.view.textStorage.attributes(at: at(h, words), effectiveRange: nil)
        return ((attributes[.font] as? UIFont)?.pointSize ?? 99) < 1
    }

    /// The middle of the marker's column, one line wide, left of `words`.
    private func marker(_ h: EditorHarness, _ words: String) -> CGPoint {
        let first = rect(h, words)
        return CGPoint(x: first.minX - MarkdownStyler.lineHeight / 2, y: first.midY)
    }

    /// The tap as UIKit gives it: the finger lands, the editor is asked, then
    /// acts. False when it leaves the tap to the text view, for the caret.
    private func tap(_ h: EditorHarness, _ point: CGPoint) -> Bool {
        let tap = FakeTap()
        tap.point = point
        _ = h.view.hitTest(point, with: Touch())
        guard h.coordinator.gestureRecognizerShouldBegin(tap) else { return false }
        h.coordinator.tapped(tap)
        settle(h)
        return true
    }

    /// The number on the first topic in the middle of the screen.
    private func topicOnScreen(_ h: EditorHarness) throws -> Int {
        let middle = CGPoint(x: 200, y: h.view.contentOffset.y + h.view.bounds.height * 0.4)
        let offset = h.view.offset(from: h.view.beginningOfDocument, to: try XCTUnwrap(h.view.closestPosition(to: middle)))
        let rest = (h.text as NSString).substring(from: offset)
        let topic = try XCTUnwrap(rest.range(of: #"(?<=- Topic )\d+"#, options: .regularExpression))
        return try XCTUnwrap(Int(rest[topic]))
    }

    func testATapOnABulletOrANumberOpensItInALongDay() throws {
        for (kind, lines) in [("Topic", ["Detail", "Leaf", "Task"]), ("Detail", ["Leaf"]), ("Leaf", []), ("Step", [])] {
            let h = reading(Self.day, down: 6000)
            defer { h.tearDown() }
            let n = try topicOnScreen(h)
            XCTAssertGreaterThan(n, 5, "well down the day")
            XCTAssertTrue(tap(h, marker(h, "\(kind) \(n)")), "\(kind): a tap on its marker is the editor's")
            let zoom = try XCTUnwrap(h.coordinator.styler.zoom, "\(kind): the block is its own page")
            XCTAssertTrue(NSLocationInRange(at(h, "\(kind) \(n)"), zoom), kind)
            for line in [kind] + lines {
                XCTAssertFalse(isHidden(h, "\(line) \(n)"), "\(kind): \(line) shows")
            }
            XCTAssertTrue(isHidden(h, "Topic \(n + 1) "), "\(kind): the next topic does not")
            let top = rect(h, "\(kind) \(n)").minY - h.view.contentOffset.y
            XCTAssertTrue((0...320).contains(top), "\(kind): its words are at the top of the screen, not on a blank page: \(top)")
            XCTAssertFalse(h.view.isFirstResponder, "\(kind): the keyboard stays down")
            XCTAssertEqual(h.text, Self.day, "\(kind): the note is as it was")
        }
    }

    func testATapOnTheWordsIsTheCarets() {
        let h = reading("- First idea\n  1. Nested step\n- \n```\n- in code\n```\n")
        defer { h.tearDown() }
        for words in ["First idea", "Nested step"] {
            let first = rect(h, words)
            for dx in stride(from: CGFloat(1), through: 40, by: 3) {
                XCTAssertFalse(tap(h, CGPoint(x: first.minX + dx, y: first.midY)), "\(words): \(dx) pt into its words")
            }
        }
        // Nothing to open: an empty item, a dash in code.
        let empty = h.view.position(from: h.view.beginningOfDocument, offset: at(h, "- \n") + 2).map(h.view.caretRect) ?? .null
        XCTAssertFalse(tap(h, CGPoint(x: empty.minX - 13, y: empty.midY)), "an empty bullet takes the caret")
        let code = rect(h, "- in code")
        XCTAssertFalse(tap(h, CGPoint(x: code.minX + 2, y: code.midY)), "code is code")
        XCTAssertNil(h.coordinator.styler.zoom)
        // The page's own bullet opens nothing more.
        XCTAssertTrue(tap(h, marker(h, "First idea")))
        XCTAssertFalse(tap(h, marker(h, "First idea")), "the bullet the page is zoomed into")
        XCTAssertTrue(tap(h, marker(h, "Nested step")), "one inside it goes a level down")
        XCTAssertEqual(h.coordinator.styler.zoom?.location, at(h, "  1. Nested"))
    }

    func testAFoldedBlockOpensWithItsLines() {
        let text = "+ Folded point\n  - Its child\n- Other\n"
        let h = reading(text)
        defer { h.tearDown() }
        let fold = { h.view.textStorage.attribute(.koreFold, at: 0, effectiveRange: nil) as? FoldMark }
        XCTAssertTrue(isHidden(h, "Its child"), "folded on the page")
        h.coordinator.zoomBlock(at: 0)
        EditorHarness.spin(0.1)
        XCTAssertFalse(isHidden(h, "Its child"), "its own page shows its lines")
        XCTAssertNil(fold(), "with nothing to fold there")
        h.coordinator.zoomOut()
        EditorHarness.spin(0.1)
        XCTAssertTrue(isHidden(h, "Its child"), "still folded on the way back")
        XCTAssertEqual(fold()?.folded, true)
        XCTAssertEqual(h.text, text)
    }

    func testABlockInsideAFoldedOneOpensWithItsLines() {
        let h = reading("+ Folded point\n  - Its child\n    - Its leaf\n- Other\n")
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: 0)
        settle(h)
        XCTAssertTrue(tap(h, marker(h, "Its child")), "a level down")
        XCTAssertFalse(isHidden(h, "Its child"), "not a blank page")
        XCTAssertFalse(isHidden(h, "Its leaf"))
        XCTAssertTrue(isHidden(h, "Folded point"))
    }

    /// Read long enough in the zoom for the hidden lines to be measured, the
    /// way back stopped a screen from the top of the day.
    func testTheWayOutIsWhereTheReaderWas() throws {
        for levels in 1...2 {
            let h = reading(Self.day, down: 6000)
            defer { h.tearDown() }
            measured(h)
            let n = try topicOnScreen(h)
            let top = { self.rect(h, "Topic \(n) ").minY - h.view.contentOffset.y }
            let before = top()
            h.coordinator.zoomBlock(at: at(h, levels == 1 ? "- Topic \(n) " : "  - Detail \(n) "))
            measured(h)
            for _ in 1...levels { h.coordinator.zoomUp() }
            XCTAssertNil(h.coordinator.styler.zoom)
            settle(h)
            XCTAssertEqual(top(), before, accuracy: 2, "at once, \(levels) up")
            measured(h)
            XCTAssertEqual(top(), before, accuracy: 2, "and once the rest has its heights, \(levels) up")
        }
    }

    /// The finger that comes down next finds the page as the way out left it:
    /// nothing here lays it out for the tap, as `settle` does.
    func testABulletOpensRightAfterTheWayOut() throws {
        for kind in ["Topic", "Detail", "Leaf"] {
            let h = reading(Self.day, down: 6000)
            defer { h.tearDown() }
            measured(h)
            let n = try topicOnScreen(h)
            h.coordinator.zoomBlock(at: at(h, "- Topic \(n) "))
            measured(h)
            h.coordinator.zoomUp()
            XCTAssertNil(h.coordinator.styler.zoom)
            EditorHarness.spin(1)
            XCTAssertTrue(tap(h, marker(h, "\(kind) \(n)")), "\(kind): the tap is the editor's")
            let zoom = try XCTUnwrap(h.coordinator.styler.zoom, "\(kind): the block is its own page")
            XCTAssertTrue(NSLocationInRange(at(h, "\(kind) \(n)"), zoom), kind)
        }
    }

    /// Every line of the note has its height, as after a moment's reading.
    private func measured(_ h: EditorHarness) {
        h.fill()
        settle(h)
    }

    /// Beside a long path the arrow was drawn wide and flat, or the first
    /// crumb stood in the middle of an empty stretch.
    func testThePathsPiecesKeepTheirSize() throws {
        let h = reading("- A topic of the weekly review, with a long name\n  - Detail\n")
        defer { h.tearDown() }
        func piece<Piece: UIView>(_ matches: (Piece) -> Bool) throws -> Piece {
            settle(h)
            var views = [try XCTUnwrap(h.view.zoomBar)]
            while let next = views.popLast() {
                if let found = next as? Piece, found.superview is UIScrollView, matches(found) { return found }
                views += next.subviews
            }
            return try XCTUnwrap(nil as Piece?)
        }
        let note: () throws -> UIButton = { try piece { (button: UIButton) in button.accessibilityLabel == "Back to Note" } }
        h.coordinator.zoomBlock(at: 0)
        let alone = try note().frame
        h.coordinator.zoomBlock(at: at(h, "  - Detail"))
        XCTAssertEqual(try note().frame, alone, "the first crumb, with a long one after it")
        let arrow: UIImageView = try piece { _ in true }
        XCTAssertEqual(arrow.frame.width, 18)
        XCTAssertEqual(arrow.contentMode, .center, "never pulled out of shape")
    }

    /// A long title was cut in the middle of a word with room beside it.
    func testALongPathFillsTheBarAndIsReadWhole() throws {
        let long = "A topic of the weekly review with a name much too long to stand beside the note"
        let h = reading("- \(long)\n  - Detail\n    - Leaf\n")
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: at(h, "    - Leaf"))
        settle(h)
        h.view.layoutIfNeeded()
        let bar = try XCTUnwrap(h.view.zoomBar)
        XCTAssertEqual(bar.frame.width, h.view.bounds.width - 2 * Tokens.space4, accuracy: 1, "all the width there is")
        let scroll = try XCTUnwrap(bar.subviews.compactMap { ($0 as? UIVisualEffectView)?.contentView.subviews.first as? UIScrollView }.first)
        XCTAssertLessThanOrEqual(scroll.contentSize.width, bar.bounds.width, "and no more")
        let crumbs = scroll.subviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(crumbs.map(\.accessibilityLabel), ["Back to Note", "Back to \(long)", "Back to Detail"])
        for short in [crumbs[0], crumbs[2]] {
            XCTAssertGreaterThanOrEqual(short.frame.width, short.intrinsicContentSize.width, "only the long one gives way")
        }
        XCTAssertLessThan(crumbs[1].frame.width, crumbs[1].intrinsicContentSize.width)
    }

    func testACrumbsShortNameSaysItIsCut() {
        XCTAssertEqual(BlockZoomPath.Crumb(title: "Topic 12 of the weekly review", range: nil).label, "Topic 12 of the weekly revi…")
        XCTAssertEqual(BlockZoomPath.Crumb(title: "Topic 12 of the weekly plan", range: nil).label, "Topic 12 of the weekly plan")
    }

    /// Zoomed in, the lines out of sight are nowhere to drop beside.
    func testTheZoomedBlockStaysWhereItIs() throws {
        let text = "- Above\n- Point\n  - Line\n- Below\n"
        let h = reading(text)
        defer { h.tearDown() }
        h.coordinator.zoomBlock(at: at(h, "- Point"))
        EditorHarness.spin(0.1)
        let drag = try XCTUnwrap(h.coordinator.blockDrag)
        let from = marker(h, "Point")
        XCTAssertTrue(drag.begin(at: from), "its menu is there")
        for step in 1...4 {
            drag.track(.changed, at: CGPoint(x: from.x, y: from.y - 10 * CGFloat(step)))
            EditorHarness.spin(0.02)
        }
        drag.track(.ended, at: CGPoint(x: from.x, y: from.y - 40))
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, text)
    }

    /// Carried to the top edge, the page scrolls more lines in above the
    /// block: it lands where it is let go, whatever place it started from.
    func testABlockCarriedUpALongNoteLandsWhereItIsLetGo() throws {
        let above = (1...8).map { "- Above \($0)\n" }
        let block = "- Long point\n" + (1...60).map { "  - Line \($0)\n" }.joined()
        for place in 2...6 {
            let h = reading(above.joined() + block)
            defer { h.tearDown() }
            let top = h.view.contentOffset.y
            h.view.setContentOffset(CGPoint(x: 0, y: rect(h, "Above 7").minY - h.view.adjustedContentInset.top), animated: false)
            EditorHarness.spin(0.2)
            let drag = try XCTUnwrap(h.coordinator.blockDrag)
            let from = marker(h, "Long point")
            XCTAssertTrue(drag.begin(at: from))
            for _ in 0..<40 where h.view.contentOffset.y > top + 1 {
                drag.track(.changed, at: CGPoint(x: from.x, y: h.view.contentOffset.y + h.view.adjustedContentInset.top + 4))
                EditorHarness.spin(0.05)
            }
            XCTAssertEqual(h.view.contentOffset.y, top, accuracy: 1, "scrolled to the top")
            let to = CGPoint(x: from.x, y: marker(h, "Above \(place)").y)
            drag.track(.changed, at: to)
            EditorHarness.spin(0.4)
            drag.track(.ended, at: to)
            EditorHarness.spin(0.9)
            XCTAssertEqual(h.text, above[..<(place - 1)].joined() + block + above[(place - 1)...].joined(), "before Above \(place)")
        }
    }

    /// A block whose lines run on below the screen: a hold brings its menu,
    /// where Zoom is, and a drag moves all of it.
    func testAHoldOnABlockLongerThanTheScreenLiftsAllOfIt() throws {
        let block = "- Long point\n" + (1...60).map { "  - Line \($0)\n" }.joined()
        let h = reading("- Above\n" + block + "- Below\n")
        defer { h.tearDown() }
        let drag = try XCTUnwrap(h.coordinator.blockDrag)
        let from = marker(h, "Long point"), to = marker(h, "Above")
        XCTAssertTrue(drag.begin(at: from), "the hold takes the block")
        for step in 1...6 {
            drag.track(.changed, at: CGPoint(x: from.x, y: from.y + (to.y - 12 - from.y) * CGFloat(step) / 6))
            EditorHarness.spin(0.02)
        }
        drag.track(.ended, at: CGPoint(x: to.x, y: to.y - 12))
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, block + "- Above\n- Below\n", "every line of it, below the screen too")
    }
}
