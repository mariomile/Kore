import XCTest
import UIKit
@testable import Kore_Native

/// A table with more columns than the page scrolls sideways: its words, a
/// touch and the caret find each other wherever it is scrolled.
@MainActor
final class WideTablesTests: XCTestCase {
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let table = "| Bed | " + months.joined(separator: " | ") + " |\n|---|" + String(repeating: "---|", count: 12) + "\n"
        + (1...4).map { bed in "| bed \(bed) | " + months.indices.map { "b\(bed)m\($0)" }.joined(separator: " | ") + " |\n" }.joined()
    private var h: EditorHarness!

    override func setUp() async throws {
        let text = "Over it\n\n\(Self.table)\nUnder it"
        h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        h.view.layoutIfNeeded()
    }

    override func tearDown() async throws {
        h.tearDown()
        h = nil
    }

    private func place(_ words: String) -> Int { (h.text as NSString).range(of: words).location }

    private func row(_ words: String) throws -> CardPart {
        try XCTUnwrap(h.view.textStorage.attribute(.koreCard, at: place(words), effectiveRange: nil) as? CardPart)
    }

    private func scroll() throws -> TableScroll { try XCTUnwrap(row("bed 1").scroll) }

    private func rect(_ words: String) -> CGRect? {
        let range = (h.text as NSString).range(of: words)
        guard let start = h.view.position(from: h.view.beginningOfDocument, offset: range.location),
              let end = h.view.position(from: start, offset: range.length), let span = h.view.textRange(from: start, to: end) else { return nil }
        return h.view.selectionRects(for: span).map(\.rect).first { $0.width > 1 && $0.height > 1 }
    }

    /// The rows laid over the text, one for each on screen.
    private var laid: [UIView] { h.view.wideTables?.stage.room.subviews.filter { $0.frame.height > 1 } ?? [] }

    func testItsWordsMoveTogetherAndLeaveAtThePagesEdge() throws {
        let scroll = try scroll()
        XCTAssertGreaterThan(scroll.farthest, 100)
        XCTAssertNil(rect("December"), "off the page")
        let march = try XCTUnwrap(rect("March")), under = try XCTUnwrap(rect("Under it"))
        scroll.move(to: 40)
        h.view.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(rect("March")).minX, march.minX - 40, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(rect("Under it")), under, "nothing else moves")
        scroll.move(to: scroll.farthest)
        XCTAssertNotNil(rect("December"))
        XCTAssertNil(rect("bed 1"), "off the page on the other side")
    }

    /// Header and rows but the dashes, drawn and in place.
    func testEachRowIsLaidOverItsLine() throws {
        XCTAssertEqual(laid.count, 5)
        let tops = laid.map(\.frame.minY).sorted(), feet = laid.map(\.frame.maxY).sorted()
        for (foot, top) in zip(feet, tops.dropFirst()) { XCTAssertEqual(foot, top, accuracy: 1.1, "a gap between two rows") }
        let first = try XCTUnwrap(rect("bed 1"))
        XCTAssertTrue(laid.contains { $0.frame.contains(CGPoint(x: first.midX, y: first.midY)) })
        let before = laid.compactMap(\.subviews.first)
        try scroll().move(to: 60)
        XCTAssertTrue(before.allSatisfy { $0.frame.minX == -60 }, "every row moves by the same")
    }

    func testATouchFindsTheWordsUnderIt() throws {
        let scroll = try scroll()
        scroll.move(to: scroll.farthest)
        h.view.layoutIfNeeded()
        let words = (h.text as NSString).range(of: "b2m11"), frame = try XCTUnwrap(rect("b2m11"))
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let hit = try XCTUnwrap(h.view.closestPosition(to: point).map { h.view.offset(from: h.view.beginningOfDocument, to: $0) })
        XCTAssertTrue(hit > words.location && hit < NSMaxRange(words), "\(hit) outside \(words)")
        XCTAssertTrue(h.view.wideTable(at: point) === scroll, "a drag there moves the table")
        XCTAssertTrue(h.view.scrollsSideways(at: point), "and not the page")
        let under = try XCTUnwrap(rect("Under it"))
        XCTAssertNil(h.view.wideTable(at: CGPoint(x: under.midX, y: under.midY)))
    }

    /// The caret's row shows its Markdown; the others stay where they are
    /// scrolled, and the table follows the caret to its column.
    func testTheTableFollowsTheCaret() throws {
        let scroll = try scroll()
        h.caret(place("b2m11") + 1)
        XCTAssertEqual(scroll.offset, scroll.farthest, accuracy: 1, "its last column shows")
        XCTAssertNil(try row("b2m11").cells)
        XCTAssertNotNil(try row("b3m11").cells)
        XCTAssertTrue(try row("b3m11").scroll === scroll)
        let at = scroll.offset
        h.type("x")
        XCTAssertEqual(scroll.offset, at, accuracy: 1, "a key moves nothing")
        h.caret(place("bed 1"))
        XCTAssertEqual(scroll.offset, 0, accuracy: 1)
    }

    /// The caret's row shows its Markdown across the page. With the room of
    /// its cells for it nothing moves; a row with less opens, and all is back
    /// in place once the caret is out.
    func testOnlyARowWithNoRoomForItsMarkdownMovesTheOnesUnderIt() throws {
        let over = try XCTUnwrap(rect("Over it")), before = try XCTUnwrap(rect("Under it")).minY
        for words in ["December", "b1m0", "b4m11"] {
            h.caret(place(words))
            XCTAssertEqual(try XCTUnwrap(rect("Over it")), over, words)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(rect("Under it")).minY, before - 0.05, "\(words): never less room")
            h.caret((h.text as NSString).length)
            XCTAssertEqual(try XCTUnwrap(rect("Under it")).minY, before, accuracy: 0.05, "\(words): the caret went")
        }
        h.tearDown()
        let sentence = "for a plain sentence that goes on for much longer than a phone is wide, so it wraps over many lines"
        let text = "Over it\n\n| Plant | Flowers | Watering | Fertilizer | Notes |\n|---|---|---|---|---|\n| rhododendron | springtime | generously | occasionally | \(sentence) |\n\nUnder it"
        h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        h.view.layoutIfNeeded()
        XCTAssertNotNil(try row("rhododendron").scroll)
        let under = try XCTUnwrap(rect("Under it")).minY
        for words in ["rhododendron", "occasionally", "so it wraps"] {
            h.caret(place(words))
            XCTAssertEqual(try XCTUnwrap(rect("Under it")).minY, under, accuracy: 0.05, "\(words): it has the room")
        }
    }

    /// A table that outgrows the page starts to scroll when the caret leaves
    /// it, never while it is written.
    func testATableStartsToScrollOnceLeft() throws {
        h.tearDown()
        h = EditorHarness(raw: "Over it\n\n| Bed | Plant | Tool | Seen |\n|---|---|---|---|\n| b1 | p1 | t1 | s1 |\n\nUnder it", selection: NSRange(location: 0, length: 0))
        XCTAssertNil(try row("p1").scroll)
        for cell in ["b1", "p1", "t1", "s1"] {
            h.caret(place(cell))
            h.type("Rhododendrons")
            XCTAssertNil(try row("Bed").scroll, "still being written")
        }
        h.caret(0)
        XCTAssertNotNil(try row("Bed").scroll)
        XCTAssertNotNil(try row("p1").cells)
    }

    /// Moving a table draws nothing again: a frame of it is far inside 8.3 ms.
    func testAScrollKeepsUp() throws {
        let scroll = try scroll()
        var frames: [Double] = []
        for step in 1...120 {
            let began = DispatchTime.now().uptimeNanoseconds
            scroll.move(to: scroll.farthest * CGFloat(step) / 120)
            h.view.layoutIfNeeded()
            CATransaction.flush()
            frames.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
        }
        frames.sort()
        print("wide_table_scroll_ms median \(frames[60]) p95 \(frames[114]) max \(frames[119])")
        XCTAssertLessThan(frames[60], 8.3)
    }
}
