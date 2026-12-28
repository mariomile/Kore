import AppKit
import XCTest
@testable import Kore_Native

/// The slowness itself shows only under a person's fingers on a 120 Hz screen,
/// so this holds the rule that cures it: no window is alone in full screen.
@MainActor
final class FullScreenCoverTests: XCTestCase {
    private func post(_ name: Notification.Name, _ window: NSWindow) {
        NotificationCenter.default.post(name: name, object: window)
    }

    func testAWindowInFullScreenIsNeverAlone() throws {
        FullScreenCover.shared.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("cover-test")

        post(NSWindow.didEnterFullScreenNotification, window)
        post(NSWindow.didEnterFullScreenNotification, window)
        let cover = try XCTUnwrap(window.childWindows?.first)
        XCTAssertEqual(window.childWindows?.count, 1)
        XCTAssertTrue(window.frame.contains(cover.frame))
        XCTAssertFalse(cover.isOpaque)
        XCTAssertGreaterThan(cover.backgroundColor.alphaComponent, 0)
        XCTAssertTrue(cover.ignoresMouseEvents)
        XCTAssertFalse(cover.canBecomeKey)

        post(NSWindow.willExitFullScreenNotification, window)
        XCTAssertEqual(window.childWindows?.count ?? 0, 0)
    }
}
