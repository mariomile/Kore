import AppKit
import XCTest
@testable import Kore_Native

/// Which two-finger swipes are the page's (back and forward) and which move
/// what is under the pointer.
@MainActor
final class SwipeNavigationTests: XCTestCase {
    /// Whether a swipe at `x` belongs to a 200-point scroller at the left of
    /// a 400-point window, holding `contentWidth` points of width.
    private func scrollerKeepsSwipe(at x: CGFloat, contentWidth: CGFloat) -> Bool {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 100))
        window.contentView?.addSubview(scroll)
        return SwipeNavigation.onSidewaysScroller(NSPoint(x: x, y: 50), in: window)
    }

    func testAWideBoardKeepsTheSwipe() {
        XCTAssertTrue(scrollerKeepsSwipe(at: 100, contentWidth: 600))
    }

    func testTheRestOfThePageKeepsItsSwipe() {
        XCTAssertFalse(scrollerKeepsSwipe(at: 300, contentWidth: 600), "beside the board")
        XCTAssertFalse(scrollerKeepsSwipe(at: 100, contentWidth: 200), "a board that fits has nowhere to scroll")
    }
}
