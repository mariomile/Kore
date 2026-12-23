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

    func testAPointerThatStaysWhereTheKeysFoundItHasNotMoved() {
        let rest = PointerRest(at: NSPoint(x: 40, y: 60))
        XCTAssertFalse(rest.moved(to: NSPoint(x: 40, y: 60)))
        XCTAssertTrue(rest.moved(to: NSPoint(x: 40, y: 61)))
    }
}
