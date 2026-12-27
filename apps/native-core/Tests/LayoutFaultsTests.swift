import XCTest

/// The rules of the page sweep, on pages drawn by hand after past bugs.
final class LayoutFaultsTests: XCTestCase {
    private let window = CGRect(x: 100, y: 0, width: 760, height: 480)

    private func faults(_ nodes: LayoutNode...) -> [String] {
        LayoutFaults.find(in: LayoutNode(frame: window, children: nodes), window: window)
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
}
