import XCTest
@testable import Kore_Native

/// A table with more columns than whole words fit is wider than the page and
/// scrolls sideways. What its columns take, and when it starts to.
final class TableScrollTests: XCTestCase {
    /// Every letter 8 points wide.
    private func page(_ width: CGFloat = 400, caret: Int? = nil, drawn: EditorSyntax.DrawnTable? = nil) -> EditorSyntax.TablePage {
        var page = EditorSyntax.TablePage(width: width, pad: 12, margin: 8) { raw, _ in
            CGFloat(EditorSyntax.cellWords(raw.trimmingCharacters(in: .whitespaces)).components(separatedBy: "\n").map(\.count).max() ?? 0) * 8
        }
        page.caret = caret
        page.drawn = { _ in drawn }
        return page
    }

    private func note(_ columns: Int, header: String = "tomatoes", cell: String = "watering") -> String {
        let row = { (word: String) in "|" + String(repeating: " \(word) |", count: columns) }
        return [row(header), row("---"), row(cell)].joined(separator: "\n")
    }

    private func line(_ text: NSString, _ words: String) -> NSRange { text.lineRange(for: text.range(of: words)) }

    private func layout(_ text: String, on page: EditorSyntax.TablePage) -> EditorSyntax.TableLayout {
        var layout = EditorSyntax.TableLayout()
        XCTAssertTrue(layout.advance(text as NSString, line(text as NSString, "|"), active: false, on: page))
        return layout
    }

    func testMoreColumnsThanThePageHoldsScroll() throws {
        for columns in [6, 14, 40] {
            let table = layout(note(columns), on: page()), scroll = try XCTUnwrap(table.scroll)
            XCTAssertTrue(table.wraps)
            XCTAssertEqual(table.edges.count, columns + 1)
            XCTAssertEqual(table.widths.min() ?? 0 >= 64, true, "a whole word of 64 points fits in every column")
            XCTAssertEqual(scroll.total, table.edges.last)
            XCTAssertGreaterThan(scroll.farthest, 0)
        }
    }

    func testATableThatFitsDoesNot() {
        XCTAssertNil(layout(note(3), on: page()).scroll)
        XCTAssertNil(layout("| a | b |\n|---|---|\n| \(String(repeating: "x", count: 300)) | two |", on: page()).scroll)
    }

    func testAHeaderIsCutAtThePagesEdge() {
        for width in stride(from: CGFloat(320), through: 700, by: 20) {
            let table = layout(note(14), on: page(width))
            let cut = zip(table.edges, table.widths).contains { left, _ in width > left + 12 + 14 && width < left + 12 + 64 - 6 }
            XCTAssertTrue(cut, "\(width) wide, nothing says there is more: \(table.edges)")
        }
    }

    func testALongCellWrapsAndAnEndlessWordBreaks() {
        let words = "a sentence that goes on for longer than any column should be"
        let table = layout("| a | b | c | d |\n|---|---|---|---|\n| \(words) | \(String(repeating: "x", count: 90)) | watering | tomatoes |", on: page(340))
        XCTAssertNotNil(table.scroll)
        XCTAssertLessThanOrEqual(table.widths[0], 200)
        XCTAssertLessThanOrEqual(table.widths[1], 340 / 2 - 24 + 40)
    }

    /// The columns don't jump away under who is typing.
    func testATableStartsToScrollOnlyOnceTheCaretLeftIt() throws {
        let before = note(4, header: "bed", cell: "mint") as NSString
        let after = before.replacingOccurrences(of: "| mint | mint |", with: "| \(String(repeating: "tomatoes", count: 3)) | \(String(repeating: "tomatoes", count: 3)) |", range: NSRange(location: 0, length: before.length)) as NSString
        let caret = before.range(of: "mint").location
        var table = layout(before as String, on: page(caret: nil))
        XCTAssertNil(table.scroll)
        let typed = page(280, caret: caret), wasFitted = EditorSyntax.DrawnTable(scroll: nil)
        table = layout(before as String, on: page(280))
        XCTAssertNil(table.scroll)
        _ = table.edit(after, line(after, "tomatoes"), delta: after.length - before.length, on: typed)
        XCTAssertNil(table.scroll, "still under the caret")
        XCTAssertNil(table.settle(after, line(after, "tomatoes"), on: page(280, caret: caret, drawn: wasFitted)), "still in the table")
        let rows = table.settle(after, line(after, "tomatoes"), on: page(280, drawn: wasFitted))
        XCTAssertNotNil(table.scroll)
        XCTAssertEqual(rows, NSRange(location: 0, length: after.length))
        // Another table was styled since: this one is read again.
        var other = EditorSyntax.TableLayout()
        XCTAssertEqual(other.settle(after, line(after, "tomatoes"), on: page(280, drawn: wasFitted)), NSRange(location: 0, length: after.length))
        XCTAssertNil(other.settle(after, line(after, "tomatoes"), on: page(280, drawn: .init(scroll: other.scroll))), "nothing left to do")
    }

    func testItScrollsOnWhileItIsTypedIn() throws {
        let before = note(14) as NSString, scroll = try XCTUnwrap(layout(before as String, on: page()).scroll)
        scroll.move(to: 200)
        let caret = before.range(of: "watering").location
        // A row more, with the caret in it: every row is read again.
        let after = (before as String) + "\n| mint |" as NSString
        var table = EditorSyntax.TableLayout()
        XCTAssertTrue(table.advance(after, line(after, "| mint"), active: false, on: page(caret: caret, drawn: .init(scroll: scroll))))
        XCTAssertTrue(table.scroll === scroll)
        XCTAssertEqual(scroll.offset, 200, "it stays where it was scrolled to")
    }

    /// The caret comes to a table that is not the one styled last: its rows
    /// know its scroll before any is measured, and a key in the header keeps it.
    func testTheCaretsRowKnowsTheScrollOfASecondTable() throws {
        let first = note(14, cell: "first"), text = "\(first)\n\n\(note(14, cell: "second"))" as NSString
        let scroll = try XCTUnwrap(layout(first, on: page()).scroll)
        scroll.move(to: 200)
        var table = EditorSyntax.TableLayout()
        XCTAssertTrue(table.advance(text, line(text, "second"), active: false, on: page()))
        let own = line(text, "first"), caret = page(caret: 4, drawn: .init(scroll: scroll))
        XCTAssertTrue(table.advance(text, own, active: true, on: caret))
        XCTAssertTrue(table.scroll === scroll)
        XCTAssertTrue(table.advance(text, own, active: false, on: caret))
        XCTAssertTrue(table.scroll === scroll)
        XCTAssertEqual(scroll.offset, 200)
    }

    /// So many columns that not even broken words fit: no pipe shows for it.
    func testColumnsWithNoRoomAtAllScrollAtOnce() {
        let wasFitted = EditorSyntax.DrawnTable(scroll: nil)
        var table = EditorSyntax.TableLayout()
        let text = note(14) as NSString
        XCTAssertTrue(table.advance(text, line(text, "watering"), active: false, on: page(caret: 4, drawn: wasFitted)))
        XCTAssertNotNil(table.scroll)
        XCTAssertFalse(table.edges.isEmpty)
    }

    // MARK: The scroll itself

    private func scroll() -> TableScroll {
        let scroll = TableScroll()
        scroll.setColumns([0, 100, 200, 300, 400, 500], width: 250)
        return scroll
    }

    func testAColumnComesIntoSightWithTheLeastMove() {
        let scroll = scroll()
        scroll.reveal(1)
        XCTAssertEqual(scroll.offset, 0)
        scroll.reveal(3)
        XCTAssertEqual(scroll.offset, 150)
        scroll.reveal(2)
        XCTAssertEqual(scroll.offset, 150)
        scroll.reveal(4)
        XCTAssertEqual(scroll.offset, 250)
        scroll.reveal(0)
        XCTAssertEqual(scroll.offset, 0)
        scroll.reveal(9)
        XCTAssertEqual(scroll.offset, 0)
        scroll.reveal(2, isCaret: true)
        XCTAssertEqual(scroll.offset, 0, "half in sight is enough for a caret")
        scroll.reveal(3, isCaret: true)
        XCTAssertEqual(scroll.offset, 150)
    }

    func testFewerColumnsKeepItInside() {
        let scroll = scroll()
        var moves = 0
        scroll.onMove = { moves += 1 }
        scroll.move(to: 250)
        scroll.move(to: 250)
        scroll.setColumns([0, 100, 200, 300], width: 250)
        XCTAssertEqual(scroll.offset, 50)
        XCTAssertEqual(moves, 2)
    }

    func testWordsPastThePageAreCutAtItsEdge() {
        let scroll = scroll()
        XCTAssertEqual(scroll.onPage(CGRect(x: -20, y: 5, width: 50, height: 10)), CGRect(x: 0, y: 5, width: 30, height: 10))
        XCTAssertNil(scroll.onPage(CGRect(x: 260, y: 5, width: 50, height: 10)))
    }

    func testTheBarSaysHowMuchIsInSight() {
        let scroll = scroll()
        XCTAssertEqual(scroll.bar(in: 240).length, 120)
        scroll.move(to: 250)
        XCTAssertEqual(scroll.bar(in: 240).start, 120)
        scroll.move(to: 300)
        XCTAssertEqual(scroll.bar(in: 240).start, 120, "pulled past the end")
    }
}
