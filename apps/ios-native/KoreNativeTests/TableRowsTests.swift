import XCTest
@testable import Kore_Native

/// Which rows an edit gives another look.
final class TableRowsTests: XCTestCase {
    private let page = EditorSyntax.TablePage(width: 400, pad: 12, margin: 8) { raw, _ in CGFloat(raw.count) * 8 }
    private let note = "words\n\n| b | c |\n|---|---|\n| 1 | 2 |\n| a much longer cell | 4 |\n\nlast"

    /// The rows to style after `old` became `new` in the note, as text, "turned"
    /// where they became a table or ended as one.
    private func restyled(_ old: String, _ new: String) -> [String] {
        var layout = EditorSyntax.TableLayout()
        let before = note as NSString
        let wasTable = EditorSyntax.table(before, before.lineRange(for: before.range(of: "| 1"))) != nil
        _ = layout.advance(before, before.lineRange(for: before.range(of: "| b")), active: false, on: page)
        let gone = before.range(of: old), text = before.replacingCharacters(in: gone, with: new) as NSString
        let edited = text.paragraphRange(for: NSRange(location: gone.location, length: (new as NSString).length))
        let change = layout.edit(text, edited, delta: text.length - before.length, on: page)
        let near = text.paragraphRange(for: NSRange(location: max(edited.location - 1, 0), length: min(NSMaxRange(edited) + 1, text.length) - max(edited.location - 1, 0)))
        return layout.rows(after: change, touching: near, in: text) { _ in wasTable }
            .map { text.substring(with: $0.range).components(separatedBy: "\n")[0] + ($0.turned ? " turned" : "") }
    }

    func testNewWordsThatLeaveTheColumnsStyleNoOtherRow() {
        XCTAssertEqual(restyled("| 1", "| 7"), [])
    }

    func testWordsThatMoveTheColumnsStyleEveryRow() {
        XCTAssertEqual(restyled("| 1", "| a cell that is by far the longest"), ["| b | c |"])
    }

    func testAnEditBesideTheTableLeavesItsRows() {
        XCTAssertEqual(restyled("words", "word"), [])
        XCTAssertEqual(restyled("\nlast", "more\nlast"), [])
    }

    func testARowThatGoesTakesItsWidthFromTheOthers() {
        XCTAssertEqual(restyled("| a much longer cell | 4 |\n", ""), ["| b | c |"])
    }

    func testRowsThatEndAsATableTurn() {
        XCTAssertEqual(restyled("| b | c |", "b"), ["|---|---| turned"])
        XCTAssertEqual(restyled("|---|---|\n", ""), ["| b | c | turned"])
    }

    /// The words over a table end in a pipe, and a newline before it puts that
    /// pipe first on a line of its own: words still, for the table starts at its header.
    func testANewlineOverATableLeavesItWhole() {
        let before = "a|\n| b | c |\n|---|---|\n| 1 | 2 |" as NSString, text = "a\n|\n| b | c |\n|---|---|\n| 1 | 2 |" as NSString
        var layout = EditorSyntax.TableLayout()
        XCTAssertTrue(layout.advance(before, before.lineRange(for: before.range(of: "| b")), active: false, on: page))
        _ = layout.edit(text, text.paragraphRange(for: NSRange(location: 1, length: 1)), delta: 1, on: page)
        XCTAssertTrue(layout.advance(text, text.lineRange(for: text.range(of: "| b")), active: false, on: page))
        XCTAssertEqual(layout.rows, EditorSyntax.table(text, text.lineRange(for: text.range(of: "| b")))?.rows)
    }

    /// Rows still waiting to be styled can have the look of two edits ago.
    func testARowDrawnOtherwiseTurnsThemAll() {
        let text = "| b | c |\n| 1 | 2 |\n| 3 | 4 |" as NSString, layout = EditorSyntax.TableLayout()
        let rows = layout.rows(after: .elsewhere, touching: NSRange(location: 0, length: 9), in: text) { $0.location == 0 }
        XCTAssertEqual(rows.map(\.turned), [true])
        XCTAssertEqual(rows.first?.range, NSRange(location: 0, length: text.length))
    }
}
