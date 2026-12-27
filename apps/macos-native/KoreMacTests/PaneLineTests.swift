import AppKit
import XCTest
@testable import Kore_Native

/// The hairlines Flat draws in the gaps between a split's panes.
@MainActor final class PaneLineTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 808, height: 608)
    private let left = UUID(), top = UUID(), foot = UUID()
    /// One pane beside two stacked ones.
    private var tree: PaneTree {
        PaneTree.pane(left).splitting(left, side: .right, with: top).splitting(top, side: .bottom, with: foot)
    }

    func testLinesThatMeetTouchAndNeverOverlap() {
        XCTAssertEqual(tree.gaps(in: bounds, gap: 8).map { $0.line(in: bounds) }, [
            CGRect(x: 403, y: 0, width: 1, height: 608),
            CGRect(x: 404, y: 303, width: 404, height: 1),
        ])
        let turned = PaneTree.pane(top).splitting(top, side: .bottom, with: foot).splitting(top, side: .right, with: left)
        XCTAssertEqual(turned.gaps(in: bounds, gap: 8).map { $0.line(in: bounds) }.sorted { $0.minX < $1.minX }, [
            CGRect(x: 0, y: 303, width: 808, height: 1),
            CGRect(x: 403, y: 0, width: 1, height: 303),
        ])
    }

    func testOnlyAFlatSplitHasLines() {
        let area = PaneArea(frame: bounds)
        func drawn(_ look: MacLook, _ tree: PaneTree?) -> Int {
            area.look = look
            area.place([:], tree: tree, focus: left)
            area.layoutSubtreeIfNeeded()
            return area.subviews.count
        }
        XCTAssertEqual(drawn(.flat, tree), 2)
        XCTAssertEqual(drawn(.standard, tree), 0)
        XCTAssertEqual(drawn(.liquidGlass, tree), 0)
        XCTAssertEqual(drawn(.flat, nil), 0, "one page, or a zoomed pane")
    }
}
