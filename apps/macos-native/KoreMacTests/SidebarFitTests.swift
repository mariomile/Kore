import XCTest
@testable import Kore_Native

/// The sidebar as its edge is dragged (Mario 2026-12-22): the row of pages
/// never outgrows the column, and past its narrowest the column closes.
final class SidebarFitTests: XCTestCase {
    func testTheRowIsNeverWiderThanItsRoom() {
        for pages in 0...7 {
            for width in stride(from: CGFloat(180), through: 780, by: 1) {
                let fit = NavFit(pages: pages, width: width)
                let buttons = CGFloat(fit.shown + (fit.shown < pages ? 1 : 0))
                XCTAssertLessThanOrEqual(buttons * 32 + max(0, buttons - 1) * fit.gap, width, "\(pages) pages in \(width)")
            }
        }
    }

    func testTheGapsCloseBeforeAPageLeavesTheRow() {
        XCTAssertEqual(NavFit(pages: 7, width: 300).gap, 4)
        let standard = NavFit(pages: 7, width: 240)
        XCTAssertEqual(standard.shown, 7, "all seven fit the default column")
        XCTAssertEqual(standard.gap, 2.5)
        XCTAssertEqual(NavFit(pages: 7, width: 180).shown, 4, "the narrowest column: four and the •••")
        XCTAssertEqual(NavFit(pages: 5, width: 180).shown, 5, "no ••• when they all fit")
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
