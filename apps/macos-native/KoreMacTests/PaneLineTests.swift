import AppKit
import SwiftUI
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

    /// The pointer where the two lines meet lights the one a press would take.
    func testOneLineIsLitWhereTwoMeet() throws {
        XCTAssertEqual(try lit(at: CGPoint(x: 408, y: 303), isAlwaysKey: true), [true, false])
        XCTAssertEqual(try lit(at: CGPoint(x: 600, y: 303), isAlwaysKey: true), [false, true])
    }

    func testNoLineIsLitInAWindowThatIsNotTheKeyOne() throws {
        XCTAssertEqual(try lit(at: CGPoint(x: 403, y: 100), isAlwaysKey: false), [false, false])
    }

    /// Which of the split's lines are lit once every one of them hears the pointer at `point`.
    private func lit(at point: CGPoint, isAlwaysKey: Bool) throws -> [Bool] {
        let window = LiveWindow.make(EmptyView(), size: bounds.size, isAlwaysKey: isAlwaysKey, in: self)
        let area = PaneArea(frame: bounds)
        window.contentView = area
        // A window opened by a test is the key one on some Macs.
        if !isAlwaysKey { window.resignKey(); window.orderOut(nil) }
        area.look = .flat
        area.place([:], tree: tree, focus: left)
        area.layoutSubtreeIfNeeded()
        let lines = area.subviews.compactMap { $0 as? PaneLine }.sorted { $0.frame.minX < $1.frame.minX }
        let moved = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: area.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for line in lines { line.mouseMoved(with: moved) }
        return lines.map(\.lit)
    }
}
