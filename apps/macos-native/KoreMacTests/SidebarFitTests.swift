import XCTest
@testable import Kore_Native

/// The sidebar as its edge is dragged (Mario 2026-12-22): the row of pages
/// never outgrows the column, and past its narrowest the column closes.
final class SidebarFitTests: XCTestCase {
    func testTheRowIsNeverWiderThanItsRoom() {
        for pages in 1...7 {
            for width in stride(from: CGFloat(180), through: 780, by: 1) {
                let shown = NavFit.shown(of: pages, in: width)
                let buttons = CGFloat(shown < pages ? shown + 1 : shown)
                XCTAssertLessThanOrEqual(buttons * 32 + (buttons - 1) * 2, width, "\(pages) pages in \(width)")
            }
        }
    }

    func testTheLastPagesGiveWayToTheMenu() {
        XCTAssertEqual(NavFit.shown(of: 7, in: 244), 7, "all seven fit the default column")
        XCTAssertEqual(NavFit.shown(of: 7, in: 184), 4, "the narrowest column: four and the •••")
        XCTAssertEqual(NavFit.shown(of: 5, in: 184), 5, "no ••• when they all fit")
    }

    func testControlsOfEverySizeShareTheTrailingAxis() {
        XCTAssertEqual(SidebarAxis.trailing(20), 6)
        XCTAssertEqual(SidebarAxis.trailing(28), 2)
        XCTAssertEqual(SidebarAxis.trailing(32), 0)
    }

    func testTheColumnHoldsAtItsNarrowestThenCloses() {
        var drag = SidebarDrag(start: 300, open: true, room: 900)
        XCTAssertEqual(drag.width(after: -50), 250)
        XCTAssertEqual(drag.width(after: -150), 200)
        XCTAssertNil(drag.width(after: -195))
        XCTAssertNil(drag.width(after: -180), "it takes more than a tremble to open again")
        XCTAssertEqual(drag.width(after: -160), 200, "the same drag pulls it back out")
        XCTAssertEqual(drag.width(after: 900), 800)
    }

    func testTheStripPullsOpenAndTheWindowCapsTheColumn() {
        var drag = SidebarDrag(start: 44, open: false, room: 384)
        XCTAssertNil(drag.width(after: 40))
        XCTAssertEqual(drag.width(after: 100), 200)
        XCTAssertEqual(drag.width(after: 600), 384)
    }
}
