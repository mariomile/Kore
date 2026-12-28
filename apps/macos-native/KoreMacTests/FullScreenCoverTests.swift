import AppKit
import XCTest
@testable import Kore_Native

/// The slowness itself shows only under a person's fingers on a 120 Hz screen,
/// so this holds the rule that cures it: no window is alone in full screen.
@MainActor
final class FullScreenCoverTests: XCTestCase {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Not the main window: its chrome stays as it is.
        window.identifier = NSUserInterfaceItemIdentifier("cover-test")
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
        let first = window(), second = window()
        for window in [first, first, second] { post(NSWindow.didEnterFullScreenNotification, window) }
        XCTAssertEqual(covers(first).count, 1)
        XCTAssertEqual(covers(second).count, 1)
        let cover = try XCTUnwrap(covers(first).first)
        XCTAssertTrue(first.frame.contains(cover.frame))
        XCTAssertFalse(cover.isOpaque)
        XCTAssertGreaterThan(cover.backgroundColor.alphaComponent, 0)

        post(NSWindow.willExitFullScreenNotification, first)
        XCTAssertEqual(covers(first).count, 0)
        XCTAssertFalse(cover.isVisible)
        XCTAssertEqual(covers(second).count, 1)
        post(NSWindow.willCloseNotification, second)
        XCTAssertEqual(covers(second).count, 0)
    }

    func testNobodyMeetsTheCover() throws {
        let window = window()
        post(NSWindow.didEnterFullScreenNotification, window)
        defer { post(NSWindow.willExitFullScreenNotification, window) }
        let cover = try XCTUnwrap(covers(window).first)
        XCTAssertTrue(cover.ignoresMouseEvents)
        XCTAssertFalse(cover.canBecomeKey)
        XCTAssertFalse(cover.canBecomeMain)
        XCTAssertTrue(cover.isExcludedFromWindowsMenu)
        XCTAssertTrue(cover.collectionBehavior.isSuperset(of: [.ignoresCycle, .transient]))
        XCTAssertFalse(cover.isAccessibilityElement())
    }
}
