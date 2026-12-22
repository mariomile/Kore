import AppKit
import XCTest
@testable import Kore_Native

@MainActor final class PaneLayoutTests: XCTestCase {
    func testSplitReservesTheGutterAndBothMinimumWidths() {
        let pane = UUID()
        let frame = CGRect(x: 0, y: 0, width: 488, height: 600)
        XCTAssertTrue(PaneArea.fits(.pane(pane), splitting: pane, side: .right, in: frame))
        XCTAssertFalse(PaneArea.fits(.pane(pane), splitting: pane, side: .right, in: frame.insetBy(dx: 1, dy: 0)))
    }

    func testNarrowNotesGiveTheSubjectTheWholeRow() {
        let grid = NotesGrid(width: 240)
        XCTAssertEqual(grid.subject, 240 - NotesTable.inset - NotesTable.trailing)
        XCTAssertEqual(grid.snippet + grid.types + grid.updated, 0)
    }

    func testNestedSplitChecksTheTargetNotTheWindow() {
        let pane = UUID()
        let tree = PaneTree.pane(pane).splitting(pane, side: .right, with: UUID())
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertFalse(PaneArea.fits(tree, splitting: pane, side: .right, in: frame))
        XCTAssertTrue(PaneArea.fits(tree, splitting: pane, side: .bottom, in: frame))
    }
}
