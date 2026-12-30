import XCTest

/// The rules of the page sweep, on pages drawn by hand after past bugs.
final class LayoutFaultsTests: XCTestCase {
    private let window = CGRect(x: 100, y: 0, width: 760, height: 480)

    private func faults(_ nodes: LayoutNode..., reach: LayoutReach = .none) -> [String] {
        LayoutFaults.find(in: LayoutNode(frame: window, children: nodes), window: window, reach: reach)
    }

    private func control(_ name: String, _ x: CGFloat, _ y: CGFloat = 10, width: CGFloat = 80, height: CGFloat = 28) -> LayoutNode {
        LayoutNode(kind: .control, name: name, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    func testAPageWithRoomForAllHasNoFault() {
        XCTAssertEqual(faults(control("New", 200), control("Sort", 280), LayoutNode(kind: .words, name: "All notes", frame: CGRect(x: 120, y: 10, width: 62, height: 18))), [])
    }

    func testAToolbarWiderThanItsPageIsCutAtTheSide() {
        XCTAssertEqual(faults(control("Display", 820)), ["cut at the side | Display"])
        XCTAssertEqual(faults(control("Back", 90)), ["cut at the side | Back"])
    }

    func testADialogTallerThanItsWindowIsCutAtTheFoot() {
        XCTAssertEqual(faults(control("Save", 700, 600)), ["cut at the foot | Save"])
        let list = LayoutNode(kind: .scroller, frame: window, children: [control("Last row", 200, 600)])
        XCTAssertEqual(faults(list), [], "a scroll brings it up")
    }

    func testTwoControlsInOnePlaceAreFoundAndOneInsideTheOtherIsNot() {
        XCTAssertEqual(faults(control("Split", 300), control("More", 350)), ["two controls in one place | More + Split"])
        XCTAssertEqual(faults(control("Row", 200, width: 400), control("Close", 560, 14, width: 20, height: 20)), [])
    }

    func testAShortLabelInTooNarrowABoxIsCut() {
        XCTAssertEqual(faults(LayoutNode(kind: .words, name: "Restore this", frame: CGRect(x: 200, y: 10, width: 30, height: 18))), ["words with no room | Restore this"])
    }

    func testWhatAScrollerHidesIsNotJudged() {
        let list = LayoutNode(kind: .scroller, frame: CGRect(x: 100, y: 100, width: 760, height: 200),
                              children: [control("Below", 200, 290), control("Beside", 300, 290), control("Lane", 840, 150)])
        XCTAssertEqual(faults(list, control("Over", 220, 300)), ["cut at the side | Lane"])
    }

    func testAStripThatScrollsSidewaysMayEndInAHalfShownPill() {
        let strip = CGRect(x: 100, y: 50, width: 760, height: 44)
        XCTAssertEqual(faults(LayoutNode(kind: .scroller, frame: strip, children: [control("All", 120, 58), control("Projects", 820, 58)])), [])
    }

    func testAHalfShownPillIsClearOfWhatStandsBesideItsRow() {
        let row = LayoutNode(kind: .scroller, frame: CGRect(x: 100, y: 50, width: 400, height: 44), children: [control("Projects", 460, 58, width: 90)])
        XCTAssertEqual(faults(LayoutNode(children: [row, control("Everyone", 508, 58)])), [])
        XCTAssertEqual(faults(LayoutNode(children: [row, control("Everyone", 480, 58)])), ["two controls in one place | Everyone + Projects"])
    }

    func testABoardWiderThanItsPageMayEndInAHalfShownLane() {
        let page = CGRect(x: 100, y: 50, width: 760, height: 400)
        let half = LayoutNode(kind: .scroller, frame: CGRect(x: 780, y: 60, width: 200, height: 380), children: [control("Card", 790, 70, width: 180)])
        let lanes = LayoutNode(kind: .scroller, frame: page, children: [control("First", 120, 70), half, control("Later", 1000, 70)])
        XCTAssertEqual(faults(lanes, reach: .right), [])
        XCTAssertEqual(faults(lanes), ["cut at the side | Card"], "any other page is too wide")
    }

    func testATimelineShowsHalfADayAtEitherSideAndNothingElseMay() {
        let page = CGRect(x: 100, y: 50, width: 760, height: 400)
        let days = LayoutNode(kind: .scroller, frame: CGRect(x: 260, y: 90, width: 600, height: 200),
                              children: [control("Gone", 60, 100), control("Half", 230, 130), control("Later", 1000, 160)])
        XCTAssertEqual(faults(LayoutNode(kind: .scroller, frame: page, children: [days, control("Today", 840, 55)]), reach: .both), ["cut at the side | Today"])
        XCTAssertEqual(faults(LayoutNode(kind: .scroller, frame: page, children: [days]), reach: .right), ["cut at the side | Half"])
    }

    func testAPageSpilledOverBothSidesIsStillCut() {
        let page = CGRect(x: 100, y: 50, width: 760, height: 400)
        let row = [control("One", 60, 70), control("Two", 840, 70), control("Three", 940, 70)]
        XCTAssertEqual(faults(LayoutNode(kind: .scroller, frame: page, children: row), reach: .right), ["cut at the side | One", "cut at the side | Two"])
    }
}
