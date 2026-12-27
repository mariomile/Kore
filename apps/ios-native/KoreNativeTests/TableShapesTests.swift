import XCTest
@testable import Kore_Native

/// The tables people and agents write: what is one, its cells, and how its columns stand.
final class TableShapesTests: XCTestCase {
    private let page = EditorSyntax.TablePage(width: 400, pad: 12, margin: 8) { raw, _ in
        CGFloat(EditorSyntax.cellWords(raw.trimmingCharacters(in: .whitespaces)).components(separatedBy: "\n").map(\.count).max() ?? 0) * 8
    }

    private func cells(_ row: String) -> [String] {
        EditorSyntax.tableCells(row).cells.map { (row as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces) }
    }

    /// The rows of the table that holds the line starting with `line`.
    private func rows(_ note: String, at line: String) -> [String]? {
        let text = note as NSString
        return EditorSyntax.table(text, text.lineRange(for: text.range(of: line)))?.rows
            .map { text.substring(with: $0).trimmingCharacters(in: .newlines) }
    }

    private func layout(_ note: String) -> EditorSyntax.TableLayout {
        var layout = EditorSyntax.TableLayout()
        XCTAssertTrue(layout.advance(note as NSString, (note as NSString).lineRange(for: NSRange(location: 0, length: 0)), active: false, on: page))
        return layout
    }

    // MARK: Cells

    func testTheBarOfALinkIsNoEndOfItsCell() {
        XCTAssertEqual(cells("| [[Roses|the roses]] | red |"), ["[[Roses|the roses]]", "red"])
        XCTAssertEqual(cells(#"| [[Roses\|the roses]] | red |"#), [#"[[Roses\|the roses]]"#, "red"])
        XCTAssertEqual(cells("| [[Roses | red |"), ["[[Roses", "red"])
    }

    func testARowWithoutOuterBarsHasAllItsCells() {
        XCTAssertEqual(cells("Bed | Plant | Water"), ["Bed", "Plant", "Water"])
        XCTAssertEqual(cells("Bed | Plant |"), ["Bed", "Plant"])
    }

    // MARK: What is a table

    func testATableWithoutOuterBarsIsOne() {
        let note = "Words\n\nBed | Plant\n--- | :---:\n1 | [[Roses|roses]]\n2 | Mint\n\nBeds | and words"
        let all = ["Bed | Plant", "--- | :---:", "1 | [[Roses|roses]]", "2 | Mint"]
        for line in ["Bed |", "---", "1 |", "2 |"] { XCTAssertEqual(rows(note, at: line), all, line) }
        XCTAssertNil(rows(note, at: "Beds"))
    }

    func testWordsWithABarAreNoTable() {
        XCTAssertNil(rows("this | that\nthese | those", at: "this"))
        XCTAssertNil(rows("this | that\n---", at: "this"))
        XCTAssertNil(rows("this | that\n--- | --- | ---", at: "this"), "GFM: as many dashes as cells")
        XCTAssertNil(rows("- this | that\n--- | ---", at: "- this"))
        XCTAssertNil(rows("[[Roses|roses]] first\n--- | ---", at: "[["))
    }

    func testWordsWithABarOverATableStayWords() {
        let note = "so | far\nBed | Plant\n--- | ---\n1 | Mint"
        XCTAssertNil(rows(note, at: "so"))
        XCTAssertEqual(rows(note, at: "1 |")?.first, "Bed | Plant")
    }

    /// A key that writes the dashes makes the rows a table, one that takes them ends it.
    func testTheDashesTurnRowsWithoutOuterBars() {
        for (note, isTable) in [("Bed | Plant\n--- | ---\n1 | Mint", true), ("Bed | Plant\n--- | \n1 | Mint", false)] {
            let text = note as NSString, layout = EditorSyntax.TableLayout()
            let turned = layout.rows(after: .elsewhere, touching: text.lineRange(for: text.range(of: "---")), in: text) { _ in !isTable }
            XCTAssertEqual(turned.map(\.turned), [true], note)
            XCTAssertEqual(turned.first?.range, NSRange(location: 0, length: text.length), note)
        }
    }

    func testAKeyInARowWithoutOuterBarsKeepsTheTable() {
        let before = "Words\n\nBed | Plant\n--- | ---\n1 | Mint" as NSString, after = "Words\n\nB | Plant\n--- | ---\n1 | Mint" as NSString
        var table = EditorSyntax.TableLayout()
        XCTAssertTrue(table.advance(before, before.lineRange(for: before.range(of: "Bed")), active: false, on: page))
        XCTAssertNotEqual(table.edit(after, after.lineRange(for: after.range(of: "B |")), delta: -2, on: page), .elsewhere)
        XCTAssertEqual(table.edit(after, after.lineRange(for: NSRange(location: 0, length: 0)), delta: 0, on: page), .elsewhere)
        XCTAssertEqual(table.rows.count, 3, "words over it leave it as it was")
    }

    // MARK: Columns

    func testColumnsHangFromTheSideTheDashesSay() {
        let table = layout("| a | b | c |\n|:---|:---:|---:|\n| 1 | 2 | 3 |")
        XCTAssertEqual(table.sides, [.leading, .center, .trailing])
        XCTAssertEqual(table.lead(of: 8, in: 0), 0)
        XCTAssertEqual(table.lead(of: 8, in: 1), (table.widths[1] - 8) / 2, accuracy: 0.01)
        XCTAssertEqual(table.lead(of: 8, in: 2), table.widths[2] - 8, accuracy: 0.01)
        XCTAssertEqual(table.lead(of: 8, in: 7), 0)
    }

    func testABreakInACellPutsTheRestUnderIt() {
        XCTAssertEqual(EditorSyntax.cellWords("mint<br>sage<BR />`<br>`"), "mint\nsage\n<br>")
        let table = layout("| a | b |\n|---|---|\n| mint<br>sage | 2 |")
        XCTAssertTrue(table.wraps, "its words take two lines, though the table fits the page")
        XCTAssertEqual(table.edges.last, 400)
        XCTAssertFalse(layout("| a | b |\n|---|---|\n| mint sage | 2 |").wraps)
    }

    func testAKeyThatEndsTheOnlyBreakPutsTheRowsBackOnOneLine() {
        let before = "| a | b |\n|---|---|\n| m<br>s | 2 |" as NSString, after = "| a | b |\n|---|---|\n| m<brs | 2 |" as NSString
        var table = layout(before as String)
        let change = table.edit(after, after.lineRange(for: after.range(of: "| m")), delta: -1, on: page)
        XCTAssertEqual(change, .columns)
        XCTAssertFalse(table.wraps)
    }

    func testACellsPlainWords() {
        XCTAssertEqual(EditorSyntax.cellTexts(#"| [[Roses\|the roses]] | red \| white | a<br>b |"#), ["[[Roses|the roses]]", "red | white", "a b"])
    }
}
