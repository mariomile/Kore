import XCTest
import UIKit
@testable import Kore_Native

/// The quick select on a real hosted editor: a finger slides along the rings
/// (`RingSlide`'s own steps) and the blocks it passes are selected. The rules
/// of what it picks are `SlidePickTests`'s.
@MainActor
final class RingSlideTests: XCTestCase {
    private var h: EditorHarness!
    private var selector: BlockSelector { h.coordinator.blockSelector! }
    private var model: BlockSelectionModel { .shared }

    /// The note, with the block at `needle` selected.
    private func open(_ content: String, selecting needle: String) {
        h = EditorHarness("x", page: true)
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.05)
        selector.select(at(needle))
        EditorHarness.spin(1)
    }

    override func tearDown() async throws {
        h?.coordinator.blockSelector?.clear()
        h?.tearDown()
        h = nil
    }

    private func at(_ needle: String) -> Int { (h.text as NSString).range(of: needle).location }

    /// The middle of the ring on the line that starts with `needle`.
    private func ring(_ needle: String) -> CGPoint {
        guard let row = selector.rings.first(where: { $0.start == at(needle) }) else {
            XCTFail("no ring on \(needle)")
            return .zero
        }
        return CGPoint(x: h.view.bounds.width - BlockSelector.ringInset, y: row.frame.midY)
    }

    private func slide(from: String, to: String) {
        let from = ring(from), to = ring(to)
        XCTAssertTrue(selector.slide.begin(at: from, toward: CGPoint(x: from.x, y: from.y + (to.y > from.y ? 10 : -10))), "a slide starts on a ring")
        for step in 1...6 { selector.slide.track(.changed, at: CGPoint(x: from.x, y: from.y + (to.y - from.y) * CGFloat(step) / 6)) }
    }

    private func lift() { selector.slide.track(.ended, at: .zero) }

    private var cards: [CGRect] {
        h.view.subviews.filter { $0.accessibilityIdentifier == "selected-block" }.map(\.frame).sorted { $0.minY < $1.minY }
    }

    private var filled: Int { h.view.subviews.compactMap { $0 as? BlockMark }.filter(\.on).count }

    private static let list = "# Title\n\n- one\n- two\n  - under two\n\nWords\n\n- [ ] three\n- four\n\nlast"

    func testSlidingDownAndBackSelectsAndGivesBack() {
        open(Self.list, selecting: "- one")
        slide(from: "- one", to: "- four")
        XCTAssertEqual(selector.starts, ["- one", "- two", "Words", "- [ ] three", "- four"].map(at), "every block passed, the one under two with it")
        XCTAssertEqual(model.state.count, 5, "the bar counts along")
        XCTAssertEqual(filled, 6, "a ring filled on every row")
        EditorHarness.spin(0.4)
        XCTAssertEqual(cards.count, 5, "a card on every block")
        for (card, next) in zip(cards, cards.dropFirst()) { XCTAssertLessThanOrEqual(card.maxY, next.minY, "no card over another") }

        selector.slide.track(.changed, at: ring("- two"))
        XCTAssertEqual(selector.starts, ["- one", "- two"].map(at), "sliding back gives the others back")
        EditorHarness.spin(0.5)
        XCTAssertEqual(cards.count, 2)
        lift()
        XCTAssertEqual(selector.starts, ["- one", "- two"].map(at), "what it picked stays")
        XCTAssertEqual(model.state.kind, .bullet, "and the bar knows what it is")
        XCTAssertEqual(h.text, Self.list, "a slide never edits")
    }

    func testUnselectingEveryBlockEndsTheSelectionOnlyWhenTheFingerLifts() {
        open(Self.list, selecting: "- [ ] three")
        selector.select(at("- four"))
        EditorHarness.spin(0.3)
        slide(from: "- four", to: "- [ ] three")
        XCTAssertEqual(selector.starts, [])
        XCTAssertTrue(selector.active && model.active, "the rings and the bar wait for the finger")
        XCTAssertEqual(model.state.count, 0)
        XCTAssertFalse(h.view.isEditable, "no keyboard under the finger")
        lift()
        XCTAssertFalse(selector.active || model.active, "lifted, the selection is over")
        EditorHarness.spin(0.5)
        XCTAssertTrue(cards.isEmpty)
    }

    func testASlideStartsOnlyOnTheRings() {
        open(Self.list, selecting: "- one")
        let on = ring("- two"), left = CGPoint(x: h.view.bounds.width - RingSlide.column - 1, y: on.y)
        XCTAssertFalse(selector.slide.begin(at: left, toward: CGPoint(x: left.x, y: left.y + 20)), "beside them the page scrolls")
        let above = CGPoint(x: on.x, y: (selector.rings.first?.frame.minY ?? 0) - 10)
        XCTAssertFalse(selector.slide.begin(at: above, toward: on), "above the first block too")
        XCTAssertEqual(h.coordinator.blockDrag?.skip?(on), true, "a hold on a ring never lifts the block")
        XCTAssertEqual(h.coordinator.blockDrag?.skip?(left), false, "one on the block still does")
        selector.clear()
        XCTAssertFalse(selector.slide.begin(at: on, toward: CGPoint(x: on.x, y: on.y + 20)), "with nothing selected there are no rings")
    }

    func testAFingerThatHardlyMovesTapsAndOneThatSlidesWithinItsBlockDoesNot() {
        open(Self.list, selecting: "- one")
        selector.select(at("last"))
        EditorHarness.spin(0.3)
        let on = ring("last")
        XCTAssertTrue(selector.slide.begin(at: on, toward: CGPoint(x: on.x, y: on.y + 10)))
        selector.slide.track(.changed, at: CGPoint(x: on.x, y: on.y + 60))
        lift()
        XCTAssertEqual(selector.starts, ["- one", "last"].map(at), "past the last block nothing changes")
        XCTAssertTrue(selector.slide.begin(at: on, toward: CGPoint(x: on.x, y: on.y + 10)))
        lift()
        XCTAssertEqual(selector.starts, [at("- one")], "a tap that slipped is still a tap")
    }

    func testAHoldOnARingLeavesTheFingerToTheSlide() {
        open(Self.list, selecting: "- one")
        let holds = (h.view.gestureRecognizers ?? []).filter { $0 is UILongPressGestureRecognizer && $0.delegate === h.coordinator }
        XCTAssertFalse(holds.isEmpty)
        for hold in holds { XCTAssertFalse(h.coordinator.gestureRecognizerShouldBegin(hold), "no hold starts while blocks are selected") }
    }

    func testFoldedLinesAreNotPicked() {
        open("Start\n\n## Closed\n\nHidden one\n\nHidden two\n\n## Open\n\nShown", selecting: "Start")
        guard let mark = h.view.textStorage.attribute(.koreFold, at: at("## Closed"), effectiveRange: nil) as? FoldMark else { return XCTFail("no fold") }
        selector.clear()
        h.coordinator.toggleFold(mark.key, in: h.view)
        EditorHarness.spin(0.6)
        selector.select(at("Start"))
        EditorHarness.spin(0.5)
        slide(from: "Start", to: "Shown")
        XCTAssertEqual(selector.starts, ["Start", "## Closed", "## Open", "Shown"].map(at), "only the rows that show")
    }

    func testAnotherWritersChangeEndsTheSlide() {
        open(Self.list, selecting: "- one")
        slide(from: "- one", to: "Words")
        h.diskChange("New first line\n\n" + Self.list)
        EditorHarness.spin(0.3)
        XCTAssertFalse(selector.slide.isOn, "the rows it knew are gone")
        XCTAssertEqual(selector.starts, ["- one", "- two", "Words"].map(at), "what it picked goes on with its blocks")
    }

    /// A finger resting at the page's edge goes on selecting, on a note long
    /// enough, and with enough of it selected, to show what a step costs.
    func testAtTheEdgeThePageScrollsAndTheSlideGoesOn() {
        let lines = (1...1500).map { "- item \($0) with a few words" }
        open(lines.joined(separator: "\n"), selecting: "- item 3 ")
        let items = lines.reduce(into: [0]) { $0.append($0.last! + $1.utf16.count + 1) }.dropLast()
        let far = Array(items[499...])
        selector.moved(to: [items[2]] + far)
        EditorHarness.spin(0.3)

        let start = ring("- item 3 "), top = h.view.contentOffset.y
        XCTAssertTrue(selector.slide.begin(at: start, toward: CGPoint(x: start.x, y: start.y + 10)))
        selector.slide.track(.changed, at: CGPoint(x: start.x, y: edge - 4))
        EditorHarness.spin(3)
        XCTAssertGreaterThan(h.view.contentOffset.y, top + 600, "the page scrolls by itself")
        let picked = selector.starts.count - far.count
        XCTAssertGreaterThan(picked, 30, "and what comes in is selected")
        XCTAssertEqual(selector.starts, items[2..<(2 + picked)] + far, "none skipped, the ones far below still there")

        var slowest = 0.0
        for step in 1...12 {
            let began = CACurrentMediaTime()
            // A frame of the scroll at the edge: the page moves, then the finger's row.
            h.view.contentOffset.y += 14
            selector.slide.track(.changed, at: CGPoint(x: start.x, y: h.view.bounds.midY + (step.isMultiple(of: 2) ? 200 : -200)))
            slowest = max(slowest, CACurrentMediaTime() - began)
        }
        print("slide step over \(selector.starts.count) blocks: \(Int(slowest * 1_000_000)) µs at worst")
        XCTAssertLessThan(slowest, 0.05, "no step stalls the page")
        let still = h.view.contentOffset.y
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.view.contentOffset.y, still, accuracy: 1, "away from the edge the page stands still")
        lift()
        XCTAssertEqual(model.state.count, selector.starts.count)
    }

    /// Where the page ends on screen: at the bar over it, not at the room a
    /// held block may have added under the text.
    private var edge: CGFloat { h.view.bounds.maxY - EdgeScroll.covered(h.view) }

    func testStartingAtTheEdgeAndLeavingItDoesNotScroll() {
        open((1...200).map { "- item \($0) with a few words" }.joined(separator: "\n"), selecting: "- item 3 ")
        let bottom = edge - 20
        let start = CGPoint(x: h.view.bounds.width - BlockSelector.ringInset, y: bottom), top = h.view.contentOffset.y
        XCTAssertTrue(selector.slide.begin(at: start, toward: CGPoint(x: start.x, y: bottom - 10)))
        EditorHarness.spin(0.4)
        XCTAssertEqual(h.view.contentOffset.y, top, accuracy: 1, "on its way up it is not asking for more below")
        selector.slide.track(.changed, at: CGPoint(x: start.x, y: bottom + 12))
        EditorHarness.spin(0.4)
        XCTAssertGreaterThan(h.view.contentOffset.y, top + 10, "deeper into the edge it is")
        lift()
    }
}
