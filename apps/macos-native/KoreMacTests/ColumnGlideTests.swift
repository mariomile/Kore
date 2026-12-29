import XCTest
@testable import Kore_Native

/// The pieces that travel with the sidebar's edge (ColumnGlide.swift).
@MainActor final class ColumnGlideTests: XCTestCase {
    private let spring = KoreTokensGen.Motion.glide

    /// Shown any sooner, the strip's icons sit under the sidebar's rows.
    func testTheStripShowsOnlyInTheRoomTheSidebarHasLeft() {
        let closing = GlideFade.strip.opacities(opening: false, spring: spring, duration: 0.5)
        XCTAssertEqual(closing.first, 0)
        XCTAssertEqual(closing[4], 0, "a third of the spring in, the sidebar still covers it")
        XCTAssertEqual(closing.last ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(closing, closing.sorted())

        let opening = GlideFade.strip.opacities(opening: true, spring: spring, duration: 0.5)
        XCTAssertEqual(opening.first, 1)
        XCTAssertEqual(opening.last, 0)
    }

    func testAPieceStartsWhereItWasAndADragMovesItAtOnce() throws {
        try XCTSkipIf(MacTokens.reduceMotion, "nothing travels under Reduce Motion")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let piece = GlideView(NSView())
        piece.frame = NSRect(x: 0, y: 0, width: 240, height: 400)
        window.contentView?.addSubview(piece)
        piece.follow(lead: 0, open: true, fade: .none)
        XCTAssertEqual(piece.layer?.isSettling, false, "it is in its place when it is made")
        piece.follow(lead: 20, open: true, fade: .none)
        XCTAssertEqual(piece.layer?.isSettling, false, "a drag of the edge: under the pointer")
        piece.follow(lead: -240, open: false, fade: .none)
        XCTAssertEqual(piece.layer?.isSettling, true)
    }
}
