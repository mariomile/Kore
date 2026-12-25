import XCTest
@testable import Kore_Native

/// The pane beside a live page: the notes it moves through replace each other
/// there, and Back does not walk them.
@MainActor final class LivePagePanesTests: XCTestCase {
    func testANoteTheScrubPassedOverIsNotInTheHistory() {
        var tab = MacTab(route: .file("Pages/People.html"))
        let page = tab.focus
        let beside = tab.split(page, side: .right, route: .note("Calls/1.md"))
        tab.focus(page)
        tab.replace(.note("Calls/2.md"), in: beside)
        tab.replace(.note("Calls/3.md"), in: beside)
        XCTAssertEqual(tab.pane(beside)?.route, .note("Calls/3.md"))
        XCTAssertEqual(tab.pane(beside)?.back, [])
        XCTAssertEqual(tab.focus, page, "the page keeps the keys")
        XCTAssertEqual(tab.pane(page)?.route, .file("Pages/People.html"))
    }
}
