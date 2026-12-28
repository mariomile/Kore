import AppKit
import XCTest
@testable import Kore_Native

/// The pointer lights the row it is on, never its neighbours.
@MainActor final class PointerSenseTests: XCTestCase {
    func testARowHearsThePointerOnlyInsideItself() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let list = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        window.contentView = list
        let rows = (0..<3).map { index in
            let row = PointerSense.Sensor(frame: NSRect(x: 0, y: CGFloat(index) * 40, width: 300, height: 32))
            list.addSubview(row)
            return row
        }
        for (index, row) in rows.enumerated() {
            for (other, _) in rows.enumerated() {
                let point = row.convert(NSPoint(x: 150, y: CGFloat(other) * 40 + 16), from: list)
                XCTAssertEqual(row.holds(point), index == other, "row \(index), pointer on \(other)")
            }
        }
    }

    /// While a page scrolls no row under a resting pointer lights up, and
    /// nothing in the page is asked for but a press. Then all is as before.
    func testAScrollingPageHoldsItsHoverUntilItStops() throws {
        UserDefaults.standard.set(true, forKey: LiveScroll.key)
        defer { UserDefaults.standard.removeObject(forKey: LiveScroll.key) }
        let frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: frame), rows = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 2000))
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 300, height: 2000)), sensor = PointerSense.Sensor(frame: rows.bounds)
        scroll.documentView = rows
        rows.addSubview(button)
        rows.addSubview(sensor)
        let page = PaneBox(content: scroll, pane: UUID())
        page.frame = frame
        let area = NSView(frame: frame)
        area.addSubview(page)
        window.contentView = area
        var lit: [Bool] = []
        sensor.change = { lit.append($0) }
        let middle = NSPoint(x: 150, y: 200)
        let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: middle, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))

        XCTAssertIdentical(page.hitTest(middle), button)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        sensor.mouseMoved(with: move)
        XCTAssertEqual(lit, [], "a row passing under the pointer is not pointed at")
        XCTAssertIdentical(page.hitTest(middle), rows, "the page itself is not searched")
        XCTAssertNil(LiveScroll.shared.target(in: page, at: NSPoint(x: 150, y: 900)), "only where it scrolls")

        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        XCTAssertIdentical(page.hitTest(middle), button)
        sensor.mouseMoved(with: move)
        XCTAssertEqual(lit.last, true)
    }

    func testAPointerThatStaysWhereTheKeysFoundItHasNotMoved() {
        let rest = PointerRest(at: NSPoint(x: 40, y: 60))
        XCTAssertFalse(rest.moved(to: NSPoint(x: 40, y: 60)))
        XCTAssertTrue(rest.moved(to: NSPoint(x: 40, y: 61)))
    }

    /// `/` typed with the pointer in the text: the menu opens over it, and
    /// Return still inserts the first row.
    func testAListKeepsTheRowTheKeysLitUntilThePointerMoves() {
        let here = NSPoint(x: 40, y: 60), there = NSPoint(x: 41, y: 60)
        var lit = LitRow()
        lit.light(0, pointer: here)
        XCTAssertNil(lit.pointed(at: 3, pointer: here), "the menu opened under it")
        lit = lit.pointed(at: 3, pointer: there) ?? lit
        XCTAssertEqual(lit.index, 3, "the pointer moved onto a row")
        lit.light(4, pointer: there)
        XCTAssertNil(lit.pointed(at: 5, pointer: there), "an arrow scrolled the list under it")
        XCTAssertEqual(lit.index, 4)
    }
}
