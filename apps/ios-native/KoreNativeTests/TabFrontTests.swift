import XCTest
@testable import Kore_Native

/// Which note a tab has on screen.
@MainActor
final class TabFrontTests: XCTestCase {
    /// The page on top is the tab's note, also when a swipe back is let go.
    func testTheTabKnowsTheNoteOnScreen() {
        let tab = TabFront(), day = UUID(), note = UUID()
        XCTAssertNil(tab.note)
        tab.show(.note("daily/2026-12-27.md"), on: day)
        tab.show(.note("a.md"), on: note)
        tab.leave(day)
        XCTAssertEqual(tab.note, "a.md")
        // A swipe back: the day appears under it, then goes again.
        tab.show(.note("daily/2026-12-27.md"), on: day)
        tab.leave(day)
        XCTAssertEqual(tab.note, "a.md", "the swipe was let go")
        tab.show(.note("daily/2026-12-27.md"), on: day)
        tab.leave(note)
        XCTAssertEqual(tab.note, "daily/2026-12-27.md")
        tab.show(.note("daily/2026-12-28.md"), on: day)
        XCTAssertEqual(tab.note, "daily/2026-12-28.md", "another day on the same page")
        tab.leave(day)
        XCTAssertNil(tab.note)
    }

    /// A folder or a type on top is where a new note is born, and no note.
    func testTheTabKnowsTheFolderOnScreen() {
        let tab = TabFront(), folder = UUID(), note = UUID()
        tab.show(.folder("Projects"), on: folder)
        XCTAssertEqual(tab.shown, .folder("Projects"))
        XCTAssertNil(tab.note)
        tab.show(.note("a.md"), on: note)
        XCTAssertEqual(tab.note, "a.md")
        tab.leave(note)
        XCTAssertEqual(tab.shown, .folder("Projects"))
    }
}
