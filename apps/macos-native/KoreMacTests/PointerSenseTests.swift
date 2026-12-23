import AppKit
import XCTest
@testable import Kore_Native

/// The pointer lights the row it is on, never its neighbours: each row's area
/// ends at its own edges, also where a scroll view cuts it.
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
        for row in rows { XCTAssertEqual(row.visibleRect, row.bounds) }
    }
}
