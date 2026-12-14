import XCTest
import UIKit
@testable import Kore_Native

/// Block selection on a real hosted editor (as EditorUIRowsBTests drives
/// it): the cards and the count agree, the gutter circles toggle blocks,
/// and a hold-and-drag carries every selected block at once.
@MainActor
final class BlockSelectionTests: XCTestCase {
    /// The starter note Mario's TestFlight screenshot shows (Vault.starterNotes).
    static let welcome = "# Welcome to Kore Native\n\nThis is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.\n\n- [ ] Open a note, type, and go back\n- [x] Every change is saved to the vault on disk\n- Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac\n\n> Speed first: the list, the editor and the save are all native."

    // MARK: Helpers

    private func opened(_ content: String) -> EditorHarness {
        let h = EditorHarness("x", page: true)
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.05)
        return h
    }

    private func at(_ h: EditorHarness, _ needle: String) -> Int { (h.text as NSString).range(of: needle).location }

    private func caret(_ h: EditorHarness, _ offset: Int) -> CGRect {
        guard let p = h.view.position(from: h.view.beginningOfDocument, offset: offset) else { return .null }
        return h.view.caretRect(for: p)
    }

    /// The selected-block cards on the page, top to bottom.
    private func cards(_ h: EditorHarness) -> [UIView] {
        h.view.subviews.filter { $0.accessibilityIdentifier == "selected-block" && $0.alpha > 0.5 }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func circles(_ h: EditorHarness) -> [UIView] {
        h.view.subviews.filter { $0.accessibilityIdentifier == "block-select-circle" }.sorted { $0.center.y < $1.center.y }
    }

    /// The circle beside the line holding `needle`.
    private func circle(_ h: EditorHarness, _ needle: String) -> UIView? {
        let y = caret(h, at(h, needle) + 2).midY
        return circles(h).min { abs($0.center.y - y) < abs($1.center.y - y) }
    }

    private final class FakeTap: UITapGestureRecognizer {
        var at: CGPoint = .zero
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private func tap(_ h: EditorHarness, at p: CGPoint) {
        let t = FakeTap()
        t.at = p
        h.coordinator.tapped(t)
        EditorHarness.spin(0.05)
    }

    /// A hold on `from`, a slide to below `to`, a let go (BlockDrag's own steps).
    private func drag(_ h: EditorHarness, from: String, to: String) -> Bool {
        guard let blocks = h.coordinator.blockDrag else { return false }
        let a = CGPoint(x: 8, y: caret(h, at(h, from)).midY)
        let b = CGPoint(x: 8, y: caret(h, at(h, to) + 1).maxY + 12)
        guard blocks.begin(at: a) else { return false }
        for i in 1...8 {
            blocks.track(.changed, at: CGPoint(x: 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8))
            EditorHarness.spin(0.02)
        }
        blocks.track(.ended, at: b)
        EditorHarness.spin(0.9)
        return true
    }

    // MARK: Count and cards

    func testTwoSelectedBlocksShowTwoCardsAndTheCountSaysTwo() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- [x] Every"))
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every"), at(h, "- Links")], "two blocks, top to bottom")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 2, "the bar counts two")
        let shown = cards(h)
        XCTAssertEqual(shown.count, 2, "one card per selected block, no more, got \(shown.map(\.frame))")
        guard shown.count == 2 else { return }
        let task = caret(h, at(h, "Every change")), links = caret(h, at(h, "Links like")), last = caret(h, at(h, "the Mac"))
        XCTAssertTrue(shown[0].frame.minY <= task.minY && shown[0].frame.maxY >= task.maxY, "the task's card covers its line: \(shown[0].frame) vs \(task)")
        XCTAssertTrue(shown[1].frame.minY <= links.minY && shown[1].frame.maxY >= last.maxY, "the bullet's card covers both its rows: \(shown[1].frame) vs \(links) ... \(last)")
        XCTAssertLessThanOrEqual(shown[0].frame.maxY, shown[1].frame.minY + 0.5, "the cards do not overlap: no double layer")
        XCTAssertEqual(shown[0].frame.minX, shown[1].frame.minX, accuracy: 0.5, "both cards share the text's inset")
        XCTAssertEqual(shown[0].frame.width, shown[1].frame.width, accuracy: 0.5, "both cards share the text's inset")
        XCTAssertEqual(shown[0].layer.cornerRadius, Tokens.radiusXl, "one rounded fill from the radius token")
    }

    func testAStartInsideASelectedBlockIsThatBlockAndCountsOnce() {
        let h = opened("- a\n  - child\n- b")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "  - child"))
        selector.select(at(h, "- a"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [0], "the parent carries its child: one block, got \(selector.starts)")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 1, "the count matches the cards")
        XCTAssertEqual(cards(h).count, 1, "one card, never a card drawn over another")
    }

    func testTheTitleKeepsItsSyntaxHiddenWhileSelecting() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        // Typing in the title, then selecting a block: the view keeps its
        // selection in the title. An edit while selecting (here Turn into,
        // as a swipe right's tick) restyled the line of that stale selection
        // as the caret's, so the title showed its `#` (TestFlight 0.3.21).
        _ = h.view.becomeFirstResponder()
        h.caret(at(h, "Welcome") + 3)
        EditorHarness.spin(0.05)
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        selector.setKind(.task)
        EditorHarness.spin(0.1)
        XCTAssertTrue(h.text.contains("- [ ] Links like"), "setup: the edit ran")
        let hash = (h.view.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 99
        XCTAssertLessThanOrEqual(hash, 1, "the H1's # takes no room while blocks are selected (no caret on its line)")
    }

    func testMoveToNoteCarriesEverySelectedBlockInOrder() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- [x] Every"))
        selector.select(at(h, "- Links"))
        try? "# Other\n".write(to: h.root.appendingPathComponent("notes/Other.md"), atomically: true, encoding: .utf8)
        selector.moveToNote(NoteSummary(path: "notes/Other.md", title: "Other", preview: "", modified: .now, folder: "notes"))
        EditorHarness.spin(0.2)
        let other = (try? String(contentsOf: h.root.appendingPathComponent("notes/Other.md"), encoding: .utf8)) ?? ""
        XCTAssertTrue(other.contains("- [x] Every change") && other.contains("- Links like"), "both blocks moved, got \(other.debugDescription)")
        XCTAssertLessThan((other as NSString).range(of: "Every").location, (other as NSString).range(of: "Links").location, "in their order")
        XCTAssertFalse(h.text.contains("Every change") || h.text.contains("Links like"), "and left this note")
    }

    // MARK: Circles

    func testSelectingShowsACircleForEveryBlockAndTappingOneToggles() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        let before = caret(h, at(h, "Links like"))
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.5)
        // Title, paragraph, two tasks, the bullet, the quote.
        XCTAssertEqual(circles(h).count, 6, "a circle beside every block")
        guard let links = circle(h, "Links like"), let task = circle(h, "Every change") else { return XCTFail("no circles") }
        XCTAssertTrue(links.accessibilityTraits.contains(.selected), "the selected block's circle is on")
        XCTAssertFalse(task.accessibilityTraits.contains(.selected), "another block's circle is off")
        XCTAssertEqual(links.accessibilityLabel, "Select block")
        XCTAssertGreaterThanOrEqual(links.bounds.width, KoreLayout.target, "a 44 pt target")
        // The page slid sideways for the gutter, the text did not wrap again.
        XCTAssertEqual(caret(h, at(h, "Links like")), before, "no line moved inside the page: no reflow")
        XCTAssertGreaterThan(h.view.convert(CGPoint(x: before.minX, y: 0), to: h.window).x, before.minX, "the text slid right on screen")
        XCTAssertLessThan(h.view.convert(links.center, to: h.window).x, h.view.convert(CGPoint(x: h.view.textContainerInset.left, y: 0), to: h.window).x, "the circle sits left of the text")

        tap(h, at: task.center)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every"), at(h, "- Links")], "a tap on a circle adds its block")
        XCTAssertTrue(task.accessibilityTraits.contains(.selected), "and fills it")
        XCTAssertEqual(h.text, Self.welcome, "a tap while selecting never edits")
        XCTAssertFalse(h.view.isFirstResponder, "nor opens the keyboard")
        tap(h, at: links.center)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every")], "a tap on a filled circle drops its block")
        tap(h, at: CGPoint(x: h.view.bounds.midX, y: caret(h, at(h, "Speed first")).maxY + 200))
        XCTAssertFalse(selector.active, "a tap on empty page ends the selection")
        EditorHarness.spin(0.5)
        XCTAssertTrue(circles(h).isEmpty, "the circles leave with it")
        XCTAssertEqual(h.view.contentOffset.x, 0, accuracy: 0.5, "and the page slides back")
    }

    // MARK: Multi-block drag

    func testDraggingThreeSelectedBlocksMovesThemTogetherAndOneUndoPutsThemBack() {
        let original = "a\nb\nc\nd\ne\nf"
        let h = opened(original)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "b"))
        selector.select(at(h, "c"))
        selector.select(at(h, "e"))
        EditorHarness.spin(0.3)
        XCTAssertTrue(drag(h, from: "b", to: "f"), "the held block lifts")
        XCTAssertEqual(h.text, "a\nd\nf\nb\nc\ne", "all three landed together below f, in their order, got \(h.text.debugDescription)")
        XCTAssertEqual(selector.starts, [at(h, "b"), at(h, "c"), at(h, "e")], "they stay selected where they landed")
        XCTAssertEqual(cards(h).count, 3, "three cards")
        h.undo()
        XCTAssertEqual(h.text, original, "one Undo restores the original text, got \(h.text.debugDescription)")
    }

    func testHoldingAnUnselectedBlockWhileSelectingCarriesItWithTheOthers() {
        let h = opened("a\nb\nc\nd")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "a"))
        EditorHarness.spin(0.3)
        XCTAssertTrue(drag(h, from: "c", to: "d"), "the held block lifts")
        XCTAssertEqual(h.text, "b\nd\na\nc", "the held block joins the selection and both move, got \(h.text.debugDescription)")
    }

    func testAHoldLetGoInPlaceSelectsTheBlock() {
        let h = opened("a\nb\nc")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector, let blocks = h.coordinator.blockDrag else { return XCTFail("no selector") }
        let p = CGPoint(x: 8, y: caret(h, at(h, "b")).midY)
        XCTAssertTrue(blocks.begin(at: p))
        blocks.track(.ended, at: p)
        EditorHarness.spin(0.6)
        XCTAssertEqual(selector.starts, [at(h, "b")], "a long press on a block selects it")
        XCTAssertEqual(h.text, "a\nb\nc", "and moves nothing")
    }
}
