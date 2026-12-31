import AppKit
import XCTest
@testable import Kore_Native

/// The closed sidebar comes out over the page for a pointer that means it,
/// and goes back once nothing holds it there.
@MainActor final class SidebarPeekTests: XCTestCase {
    private var peek: SidebarPeek!
    private var isOver = true
    private var isBusy = false
    private var isBarred = false

    override func setUp() async throws {
        (isOver, isBusy, isBarred) = (true, false, false)
        peek = SidebarPeek()
        peek.holdsPointer = { [unowned self] in isOver }
        peek.isBusy = { [unowned self] in isBusy }
        peek.isBarred = { [unowned self] in isBarred }
    }

    override func tearDown() async throws { peek.hide() }

    private func wait(_ time: Duration) async { try? await Task.sleep(for: time) }

    func testItComesForAPointerThatRestsOnTheEdge() async {
        peek.pointer(onEdge: true)
        XCTAssertFalse(peek.isShown, "not at the first touch")
        await wait(SidebarPeek.dwell * 2)
        XCTAssertTrue(peek.isShown)
    }

    func testAPointerPassingByBringsNothing() async {
        peek.pointer(onEdge: true)
        await wait(.milliseconds(40))
        peek.pointer(onEdge: false)
        await wait(SidebarPeek.dwell * 2)
        XCTAssertFalse(peek.isShown)
    }

    func testAnOpenSidebarOrADialogBarsIt() async {
        isBarred = true
        peek.pointer(onEdge: true)
        await wait(SidebarPeek.dwell * 2)
        XCTAssertFalse(peek.isShown)
    }

    func testItGoesOnceThePointerHasBeenAway() async {
        peek.show()
        await wait(SidebarPeek.grace * 2)
        XCTAssertTrue(peek.isShown, "the pointer is on it")
        isOver = false
        await wait(SidebarPeek.grace / 3)
        XCTAssertTrue(peek.isShown, "a slip past its edge")
        isOver = true
        await wait(SidebarPeek.grace * 2)
        XCTAssertTrue(peek.isShown)
        isOver = false
        await wait(SidebarPeek.grace * 3)
        XCTAssertFalse(peek.isShown)
    }

    func testAMenuOrADragOutOfItHoldsIt() async {
        peek.show()
        (isOver, isBusy) = (false, true)
        await wait(SidebarPeek.grace * 3)
        XCTAssertTrue(peek.isShown)
        isBusy = false
        await wait(SidebarPeek.grace * 3)
        XCTAssertFalse(peek.isShown)
    }

    func testTheTabsAndThePageKeepTheirPlaceAsTheSidebarCloses() {
        let session = MacSession()
        let kept = (session.sidebarTabs, session.showsSidebar)
        defer { (session.sidebarTabs, session.showsSidebar) = kept }
        session.sidebarTabs = true
        session.showsSidebar = true
        XCTAssertEqual(session.controlsOnPage, 0, "over the sidebar they take nothing of the page")
        session.showsSidebar = false
        XCTAssertTrue(session.tabsInSidebar)
        XCTAssertGreaterThan(session.controlsOnPage, 100, "the page's line starts after the arrows")
        let column = session.sideColumn
        session.sidebarPeek.show()
        XCTAssertTrue(session.sidebarInSight)
        XCTAssertEqual(session.sideColumn, column, "the page does not make room for it")
        session.showsSidebar = true
        XCTAssertFalse(session.sidebarPeek.isShown, "opened for good")
        session.showsSidebar = false
        session.sidebarTabs = false
        XCTAssertEqual(session.controlsOnPage, 0, "with the tabs above, the page is under their line")
    }
}
