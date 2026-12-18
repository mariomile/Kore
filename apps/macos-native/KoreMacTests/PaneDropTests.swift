import AppKit
import XCTest
@testable import Kore_Native

/// A tab dragged onto the tab in front (Tauri's tab-drop-collision rules):
/// a split's rim, a pane's outer quarter, else its middle.
@MainActor final class PaneDropTests: XCTestCase {
    private func area(_ tree: PaneTree?, panes: [UUID]) -> PaneArea {
        let area = PaneArea(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        let boxes = Dictionary(uniqueKeysWithValues: panes.map { ($0, PaneBox(content: NSView(), pane: $0)) })
        for box in boxes.values { area.addSubview(box) }
        area.place(boxes, tree: tree, focus: panes[0])
        area.layoutSubtreeIfNeeded()
        return area
    }

    func testOnePageTakesItsEdgesAndMiddle() {
        let page = UUID()
        let area = area(nil, panes: [page])
        XCTAssertEqual(area.zone(at: NSPoint(x: 500, y: 300))?.zone, .middle)
        XCTAssertEqual(area.zone(at: NSPoint(x: 980, y: 300))?.zone, .side(.right))
        XCTAssertEqual(area.zone(at: NSPoint(x: 500, y: 590))?.zone, .side(.bottom))
        // A corner goes to the nearer outer edge.
        XCTAssertEqual(area.zone(at: NSPoint(x: 30, y: 10))?.zone, .side(.top))
        XCTAssertEqual(area.zone(at: NSPoint(x: 500, y: 300))?.target, page)
    }

    func testASplitsRimRunsItsWholeEdge() {
        let left = UUID(), right = UUID()
        let tree = PaneTree.pane(left).splitting(left, side: .right, with: right)
        let area = area(tree, panes: [left, right])
        let rim = area.zone(at: NSPoint(x: 995, y: 300))
        XCTAssertEqual(rim?.target, tree.id)
        XCTAssertEqual(rim?.zone, .side(.right))
        // Just inside the right pane, its own left band.
        let band = area.zone(at: NSPoint(x: 540, y: 300))
        XCTAssertEqual(band?.target, right)
        XCTAssertEqual(band?.zone, .side(.left))
        XCTAssertEqual(area.zone(at: NSPoint(x: 250, y: 300))?.zone, .middle)
    }

    func testAnAdoptedPaneKeepsItsHistoryAndTheFocus() {
        var tab = MacTab(route: .today)
        var page = MacPane(route: .tasks)
        page.visit(.allNotes)
        tab.adopt(page, at: tab.focus, side: .right)
        XCTAssertEqual(tab.panes.count, 2)
        XCTAssertEqual(tab.focus, page.id)
        XCTAssertEqual(tab.route, .allNotes)
        XCTAssertEqual(tab.back, [.tasks])
        XCTAssertEqual(tab.tree.leaves.last, page.id)
    }

    /// The top-right pane (where the closed rail's opener joins the corner
    /// row): the right one of two side by side, the top one of two stacked.
    func testTheCornerPaneIsTheTopRightOne() {
        var row = MacTab(route: .today)
        let left = row.focus
        let right = row.split(left, side: .right, route: .tasks)
        XCTAssertEqual(row.cornerPane, right)
        var column = MacTab(route: .today)
        let top = column.focus
        column.split(top, side: .bottom, route: .tasks)
        XCTAssertEqual(column.cornerPane, top)
        column.split(top, side: .right, route: .chat)
        XCTAssertNotEqual(column.cornerPane, top)
    }
}
