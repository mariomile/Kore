import XCTest
@testable import Kore_Native

/// The sidebar as its edge is dragged (Mario 2026-12-22): the row of pages
/// never outgrows the column, and past its narrowest the column closes.
final class SidebarFitTests: XCTestCase {
    func testTheRowIsNeverWiderThanItsRoom() {
        for width in stride(from: SidebarDrag.narrowest, through: SidebarDrag.widest, by: 1) {
            // The pages and the •••, between insets that centre the end glyphs 24 pt in.
            let buttons = CGFloat(NavFit.room(in: width) + 1)
            XCTAssertLessThanOrEqual(2 * 10 + buttons * 28 + (buttons - 1) * 2, width, "in \(width)")
        }
    }

    func testSevenPagesAndTheMenuFitTheDefaultColumn() {
        XCTAssertEqual(NavFit.room(in: MacTokens.sidebarWidth), 7)
        XCTAssertEqual(NavFit.room(in: SidebarDrag.narrowest), 5, "the narrowest column: five and the •••")
    }

    func testTheStripKeepsItsMenuInTheShortestWindow() {
        XCTAssertEqual(NavFit.room(inStrip: 700), 7)
        XCTAssertEqual(NavFit.room(inStrip: 460), 7)
        XCTAssertEqual(NavFit.room(inStrip: 436), 6)
        XCTAssertEqual(NavFit.room(inStrip: .infinity), 7)
    }

    func testAPageWithNoButtonIsInTheMenu() {
        let row = PageRow(available: SidebarPage.allCases, kept: [.daily, .tasks, .chat], room: 2)
        XCTAssertEqual(row.shown, [.daily, .tasks])
        XCTAssertEqual(Set(row.shown + row.more), Set(SidebarPage.allCases), "every page is in one or the other")
        XCTAssertEqual(row.more.count, SidebarPage.allCases.count - 2)
    }

    func testControlsOfEverySizeShareTheAxis() {
        XCTAssertEqual(SidebarAxis.glyphPad(20), 6)
        XCTAssertEqual(SidebarAxis.glyphPad(28), 2)
        XCTAssertEqual(SidebarAxis.glyphPad(32), 0)
        XCTAssertEqual(SidebarAxis.titleBarLead + 14, 24, "the title bar's 28 pt button is centred on it too")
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
        var drag = SidebarDrag(start: 40, open: false, room: 384)
        XCTAssertNil(drag.width(after: 40))
        XCTAssertEqual(drag.width(after: 100), 200)
        XCTAssertEqual(drag.width(after: 600), 384)
    }
}
