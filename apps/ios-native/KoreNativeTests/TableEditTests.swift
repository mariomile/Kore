import XCTest
@testable import Kore_Native

/// A table changed by hand: its rows and columns, each cell as it was written.
final class TableEditTests: XCTestCase {
    private let table = "| Name | Role |\n|---|:-:|\n| Ada | Math |\n"

    /// `text` after `command` on its first table, with the words after the caret.
    private func run(_ command: TableEdit, _ text: String, row: Int, column: Int) throws -> (text: String, after: String)? {
        let table = try XCTUnwrap(table(in: text))
        guard let edit = command.apply(to: table, row: row, column: column) else { return nil }
        let new = (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
        return (new, (new as NSString).substring(from: edit.caret))
    }

    private func table(in text: String) -> TableText? { TableText(at: (text as NSString).range(of: "|").location, in: text as NSString) }

    private func column(_ index: Int, of text: String) throws -> [String] {
        let table = try XCTUnwrap(table(in: text))
        return table.bodyRows.map { table.words(row: $0, column: index) }
    }

    // MARK: Rows

    func testARowGoesInUnderTheOneAskedWithTheCaretInIt() throws {
        let below = try XCTUnwrap(run(.rowBelow, table, row: 2, column: 1))
        XCTAssertEqual(below.text, table + "|  |  |\n")
        XCTAssertEqual(below.after, " |\n")
        XCTAssertEqual(try run(.rowBelow, table, row: 0, column: 0)?.text, "| Name | Role |\n|---|:-:|\n|  |  |\n| Ada | Math |\n", "under the dashes")
        XCTAssertEqual(try run(.rowAbove, table, row: 2, column: 0)?.text, "| Name | Role |\n|---|:-:|\n|  |  |\n| Ada | Math |\n")
    }

    func testARowAtTheNotesEndNeedsNoNewlineThere() throws {
        let text = "Words\n\n| A |\n|---|\n| 1 |"
        XCTAssertEqual(try run(.rowBelow, text, row: 2, column: 0)?.text, text + "\n|  |")
        XCTAssertEqual(try run(.deleteRow, text, row: 2, column: 0)?.text, "Words\n\n| A |\n|---|")
    }

    func testRowsMoveInsideTheBodyAlone() throws {
        let text = "| A |\n|---|\n| 1 |\n| 2 |\n"
        let up = try XCTUnwrap(run(.rowUp, text, row: 3, column: 0))
        XCTAssertEqual(up.text, "| A |\n|---|\n| 2 |\n| 1 |\n")
        XCTAssertEqual(up.after, "2 |\n| 1 |\n")
        XCTAssertNil(try run(.rowUp, text, row: 2, column: 0), "never above the dashes")
        XCTAssertNil(try run(.rowDown, text, row: 0, column: 0), "the header stays")
        XCTAssertNil(try run(.rowDown, text, row: 3, column: 0))
        XCTAssertEqual(try run(.rowUp, "| A |\n|---|\n| 1 |\n| 2 |", row: 3, column: 0)?.text, "| A |\n|---|\n| 2 |\n| 1 |")
    }

    func testDeletingARowLeavesTheHeaderAndTheDashes() throws {
        let gone = try XCTUnwrap(run(.deleteRow, table, row: 2, column: 1))
        XCTAssertEqual(gone.text, "| Name | Role |\n|---|:-:|\n")
        XCTAssertTrue(gone.after.hasPrefix("Role"))
        XCTAssertNil(try run(.deleteRow, table, row: 0, column: 0))
        XCTAssertNil(try run(.deleteRow, table, row: 1, column: 0))
    }

    // MARK: Columns

    func testANewColumnHasANameToWriteOver() throws {
        let right = try XCTUnwrap(run(.columnRight, table, row: 0, column: 0))
        XCTAssertEqual(right.text, "| Name | Column 3 | Role |\n|---| --- |:-:|\n| Ada |  | Math |\n")
        XCTAssertTrue(right.after.hasPrefix("Column 3"))
        XCTAssertEqual(try run(.columnLeft, table, row: 2, column: 0)?.text, "| Column 3 | Name | Role |\n| --- |---|:-:|\n|  | Ada | Math |\n")
    }

    func testAColumnMovesWithItsSide() throws {
        let moved = try XCTUnwrap(run(.moveLeft, table, row: 2, column: 1))
        XCTAssertEqual(moved.text, "| Role | Name |\n|:-:|---|\n| Math | Ada |\n")
        XCTAssertTrue(moved.after.hasPrefix("Math"))
        XCTAssertNil(try run(.moveRight, table, row: 0, column: 1))
        XCTAssertEqual(try run(.moveRight, "| A | B |\n|---|---|\n| 1 |\n", row: 0, column: 0)?.text, "| B | A |\n|---|---|\n|  | 1 |\n", "a short row is filled")
    }

    func testDeletingAColumn() throws {
        XCTAssertEqual(try run(.deleteColumn, table, row: 2, column: 1)?.text, "| Name |\n|---|\n| Ada |\n")
        XCTAssertNil(try run(.deleteColumn, "| A |\n|---|\n", row: 0, column: 0), "the last one stays")
    }

    func testAligningWritesTheDashesAlone() throws {
        XCTAssertEqual(try run(.alignRight, table, row: 2, column: 0)?.text, "| Name | Role |\n|---:|:-:|\n| Ada | Math |\n")
        XCTAssertEqual(try run(.alignLeft, table, row: 2, column: 1)?.text, "| Name | Role |\n|---|---|\n| Ada | Math |\n")
        XCTAssertNil(try run(.alignCenter, table, row: 2, column: 1), "it is already")
        XCTAssertEqual(try run(.alignCenter, "| A |\n| ----- |\n| 1 |\n", row: 0, column: 0)?.text, "| A |\n| :-----: |\n| 1 |\n")
    }

    // MARK: Size

    private func resized(_ text: String, to width: Int, by height: Int) throws -> String {
        var table = try XCTUnwrap(table(in: text))
        table.resize(to: width, by: height)
        guard let edit = table.edit(caretIn: 0, 0) else { return text }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
    }

    func testATableGrowsAndGivesBackWhatItGrew() throws {
        let grown = try resized("| A |\n|---|\n| 1 |\n", to: 3, by: 2)
        XCTAssertEqual(grown, "| A | Column 2 | Column 3 |\n|---| --- | --- |\n| 1 |  |  |\n|  |  |  |\n")
        XCTAssertEqual(try resized(grown, to: 1, by: 1), "| A |\n|---|\n| 1 |\n")
    }

    func testATableNeverShrinksPastWords() throws {
        XCTAssertEqual(try resized(table, to: 1, by: 0), table, "its only row and its last column have words")
        XCTAssertEqual(try resized("| A | B |\n|---|---|\n| 1 |  |\n", to: 1, by: 1), "| A | B |\n|---|---|\n| 1 |  |\n", "a name is words")
        XCTAssertEqual(try resized("| A |\n|---|\n|  |\n|  |\n", to: 1, by: 0), "| A |\n|---|\n|  |\n", "one row stays")
    }

    func testAColumnKoreNamedIsNothingWhereverItWentTo() throws {
        let moved = try XCTUnwrap(table(in: "| A | Column 3 | Column 2 | Notes |\n|---|---|---|---|\n| 1 |  |  |  |\n"))
        XCTAssertEqual((0..<moved.width).map { moved.isEmpty(column: $0) }, [false, true, true, false], "a name of the writer's own is words")
    }

    func testEachCellIsFoundAgainWhereItWent() throws {
        var table = try XCTUnwrap(table(in: "| A | B |\n|---|---|\n| b | 2 |\n| a | 1 |\n"))
        table.sort(by: 0, ascending: true)
        table.addColumn(at: 0)
        XCTAssertEqual(table.place(ofOld: 2, 1).map { [$0.row, $0.column] }, [3, 2])
        table.removeRow(3)
        XCTAssertNil(table.place(ofOld: 2, 1))
        XCTAssertEqual(table.place(ofOld: 3, 0).map { [$0.row, $0.column] }, [2, 1])
    }

    // MARK: As it was written

    func testCellsKeepTheirMarksPipesAndSpaces() throws {
        let text = "| a \\| b |   [[Note|alias]]   |\n|---|---|\n| **x** |`c`|\n"
        XCTAssertEqual(try run(.moveRight, text, row: 0, column: 0)?.text, "|   [[Note|alias]]   | a \\| b |\n|---|---|\n|`c`| **x** |\n")
    }

    func testOnlyTheLinesThatChangeAreWritten() throws {
        let text = "| A |\n|---|\n| 1 |\n| 2 |\n| 3 |\n| 4 |\n", place = (text as NSString)
        let edit = try XCTUnwrap(TableEdit.rowDown.apply(to: XCTUnwrap(table(in: text)), row: 3, column: 0))
        XCTAssertEqual(place.substring(with: edit.range), "| 2 |\n| 3 |\n")
    }

    func testATableWithoutOuterPipesGetsThemWhereACellComes() throws {
        XCTAssertEqual(try run(.columnRight, "Name | Role\n---|---\nAda | Math\\\n", row: 0, column: 1)?.text,
                       "| Name | Role | Column 3 |\n| ---|--- | --- |\n| Ada | Math\\ |  |\n")
        XCTAssertEqual(try run(.rowBelow, "Name | Role\n---|---\nAda | Math\n", row: 2, column: 0)?.text, "Name | Role\n---|---\nAda | Math\n|  |  |\n")
    }

    func testAnIndentAndWindowsNewlinesStay() throws {
        XCTAssertEqual(try run(.rowBelow, "- item\n  | A |\n  |---|\n  | 1 |\n", row: 2, column: 0)?.text, "- item\n  | A |\n  |---|\n  | 1 |\n  |  |\n")
        XCTAssertEqual(try run(.rowUp, "| A |\r\n|---|\r\n| 1 |\r\n| 2 |\r\n", row: 3, column: 0)?.text, "| A |\r\n|---|\r\n| 2 |\r\n| 1 |\r\n")
    }

    func testTheBlocksIdStaysOnTheLastLine() throws {
        XCTAssertEqual(try run(.rowUp, "| A |\n|---|\n| 1 |\n| 2 | ^plan01\n", row: 3, column: 0)?.text, "| A |\n|---|\n| 2 |\n| 1 | ^plan01\n")
        // Beside the dashes it would make the table none: the only row stays, emptied.
        XCTAssertEqual(try run(.deleteRow, "| A |\n|---|\n| 1 | ^plan01\n", row: 2, column: 0)?.text, "| A |\n|---|\n|  | ^plan01\n")
    }

    // MARK: Order

    private func sorted(_ cells: [String], ascending: Bool = true) -> [String] {
        TableOrder(cells).sorted(ascending: ascending).map { cells[$0] }
    }

    func testSortingMovesWholeRowsAndKeepsEqualOnesInPlace() throws {
        let text = "| Who | N |\n|---|---|\n| b | 2 |\n|  | 9 |\n| a | 2 |\n| c | 1 |\n"
        let up = try XCTUnwrap(run(.sortAscending, text, row: 0, column: 0)?.text)
        XCTAssertEqual(try column(0, of: up), ["a", "b", "c", ""])
        XCTAssertEqual(try column(1, of: up), ["2", "2", "1", "9"])
        XCTAssertEqual(try column(0, of: XCTUnwrap(run(.sortDescending, text, row: 0, column: 0)?.text)), ["c", "b", "a", ""], "an empty cell is last both ways")
        XCTAssertEqual(try column(0, of: XCTUnwrap(run(.sortAscending, text, row: 0, column: 1)?.text)), ["c", "b", "a", ""])
    }

    func testNumbersSortByHowMuchTheyAre() {
        XCTAssertEqual(sorted(["10", "9", "-3", "2.5"]), ["-3", "2.5", "9", "10"])
        XCTAssertEqual(sorted(["€1,200", "€90", "€1,100.50"]), ["€90", "€1,100.50", "€1,200"])
        XCTAssertEqual(sorted(["1.200,5", "90", "1.100"]), ["90", "1.100", "1.200,5"])
        XCTAssertEqual(sorted(["1,5", "1,25", "0,9"]), ["0,9", "1,25", "1,5"])
        XCTAssertEqual(sorted(["12 km", "**3 km**", "7 km"]), ["**3 km**", "7 km", "12 km"])
        XCTAssertEqual(sorted(["9:30", "10:15", "8:00"]), ["8:00", "9:30", "10:15"])
    }

    func testDatesSortByWhen() {
        XCTAssertEqual(sorted(["8 Mar 2027", "Jan 8, 2027", "25 Dec 2026"]), ["25 Dec 2026", "Jan 8, 2027", "8 Mar 2027"])
        XCTAssertEqual(sorted(["2027-03-01", "[[2026-12-31]]", "2027-01-15"]), ["[[2026-12-31]]", "2027-01-15", "2027-03-01"])
        XCTAssertEqual(sorted(["9 Feb", "20 Jan", "Mon 3 Feb"]), ["20 Jan", "Mon 3 Feb", "9 Feb"])
        XCTAssertEqual(sorted(["25/12/2026", "13/01/2026", "14/02/2026"]), ["13/01/2026", "14/02/2026", "25/12/2026"])
    }

    func testOpenTasksComeFirstAndWordsAsTheSystemSorts() {
        XCTAssertEqual(sorted(["[x] pay", "[ ] call", "[X] send"]), ["[ ] call", "[x] pay", "[X] send"])
        XCTAssertEqual(sorted(["Row 10", "row 2", "Éclair", "Elm"]), ["Éclair", "Elm", "row 2", "Row 10"])
        XCTAssertEqual(sorted(["[[Zed|apple]]", "**Pear**", "fig"]), ["[[Zed|apple]]", "fig", "**Pear**"], "by the words shown")
        XCTAssertEqual(sorted(["5", "many", "12"]), ["5", "12", "many"], "a word among numbers: all are words")
    }

    // MARK: What is offered

    func testTheMenusOfferWhatApplies() throws {
        let two = try XCTUnwrap(table(in: "| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n"))
        XCTAssertEqual(TableEdit.forRow(0, of: two), [.rowBelow])
        XCTAssertEqual(TableEdit.forRow(2, of: two), [.rowAbove, .rowBelow, .rowDown, .deleteRow])
        XCTAssertTrue(TableEdit.forColumn(0, of: two).contains(.sortAscending))
        XCTAssertFalse(TableEdit.forColumn(0, of: two).contains(.moveLeft))
        let one = try XCTUnwrap(table(in: "| A |\n|---|\n| 1 |\n"))
        XCTAssertFalse(TableEdit.forColumn(0, of: one).contains(.deleteColumn))
        XCTAssertFalse(TableEdit.forColumn(0, of: one).contains(.sortAscending), "one row has no order")
    }

    func testColumnUnderTheCaret() {
        XCTAssertEqual(EditorSyntax.column(at: 3, in: "| Ada | Math |"), 0)
        XCTAssertEqual(EditorSyntax.column(at: 9, in: "| Ada | Math |"), 1)
        XCTAssertEqual(EditorSyntax.column(at: 1, in: "Ada | Math"), 0)
        XCTAssertEqual(EditorSyntax.column(at: 7, in: "Ada | Math"), 1)
    }
}
