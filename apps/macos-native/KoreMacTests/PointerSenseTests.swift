import AppKit
import XCTest
@testable import Kore_Native

/// The pointer lights the row it is on, never its neighbours.
@MainActor final class PointerSenseTests: XCTestCase {
    func testScrollingKeepsTheSameVisibleTrackingArea() throws {
        for view: NSView in [NotesTableView(), BlockGrip()] {
            view.updateTrackingAreas()
            let area = try XCTUnwrap(view.trackingAreas.first { ($0.owner as AnyObject?) === view && $0.options.contains(.inVisibleRect) })
            view.setBoundsOrigin(NSPoint(x: 0, y: 120))
            view.updateTrackingAreas()
            XCTAssertTrue(view.trackingAreas.contains { $0 === area })
        }
    }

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
