import AppKit
import XCTest
@testable import Kore_Native

/// The slowness itself shows only under a person's fingers on a 120 Hz screen,
/// so this holds the rule that cures it: no window is alone in full screen.
@MainActor
final class FullScreenCoverTests: XCTestCase {
    private func made(_ name: String = "note-cover-test") -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(name)
        return window
    }

    private func post(_ name: Notification.Name, _ window: NSWindow) {
        NotificationCenter.default.post(name: name, object: window)
    }

    private func covers(_ window: NSWindow) -> [FullScreenCover] {
        (window.childWindows ?? []).compactMap { $0 as? FullScreenCover }
    }

    // The app under test has installed the covers at launch.

    func testAWindowInFullScreenIsNeverAlone() throws {
        let first = made(), second = made()
        for window in [first, first, second] { post(NSWindow.didEnterFullScreenNotification, window) }
        XCTAssertEqual(covers(first).count, 1)
        XCTAssertEqual(covers(second).count, 1)
        let cover = try XCTUnwrap(covers(first).first)
        XCTAssertTrue(first.frame.contains(cover.frame))
        XCTAssertFalse(cover.isOpaque)
        XCTAssertGreaterThan(cover.backgroundColor.alphaComponent, 0)

        // Its screen changes size.
        first.setFrame(NSRect(x: 0, y: 0, width: 300, height: 200), display: false)
        post(NSWindow.didResizeNotification, first)
        XCTAssertTrue(first.frame.contains(cover.frame))

        post(NSWindow.willExitFullScreenNotification, first)
        XCTAssertEqual(covers(first).count, 0)
        XCTAssertEqual(covers(second).count, 1)
        post(NSWindow.willCloseNotification, second)
        XCTAssertEqual(covers(second).count, 0)
    }

    /// A film in full screen is macOS's own window, and best shown the short way.
    func testAWindowThatIsNotKoresHasNone() {
        let film = made("film")
        post(NSWindow.didEnterFullScreenNotification, film)
        XCTAssertEqual(covers(film).count, 0)
    }

    func testNobodyMeetsTheCover() throws {
        let window = made()
        post(NSWindow.didEnterFullScreenNotification, window)
        defer { post(NSWindow.willExitFullScreenNotification, window) }
        let cover = try XCTUnwrap(covers(window).first)
        // In sight while another app is in use, and there for no one.
        XCTAssertFalse(cover.hidesOnDeactivate)
        XCTAssertTrue(cover.ignoresMouseEvents)
        XCTAssertFalse(cover.canBecomeKey)
        XCTAssertFalse(cover.canBecomeMain)
        XCTAssertTrue(cover.isExcludedFromWindowsMenu)
        XCTAssertTrue(cover.collectionBehavior.isSuperset(of: [.ignoresCycle, .transient]))
        XCTAssertFalse(cover.isAccessibilityElement())
    }
}
