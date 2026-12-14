import XCTest
@testable import Kore_Native

final class TableEditTests: XCTestCase {
    private let table = "| Name | Role |\n|---|:-:|\n| Ada | Math |\n"

    func testRowBelowAddsAnEmptyRowAndPutsTheCaretInIt() throws {
        let (text, caret) = try XCTUnwrap(TableEdit.rowBelow.apply(to: table, row: 2, column: 0))
        XCTAssertEqual(text, "| Name | Role |\n| --- | :-: |\n| Ada | Math |\n|   |   |\n")
        XCTAssertEqual((text as NSString).substring(from: caret), "  |   |\n")
    }

    func testRowBelowTheHeaderGoesUnderTheSeparator() throws {
        let (text, _) = try XCTUnwrap(TableEdit.rowBelow.apply(to: table, row: 0, column: 0))
        XCTAssertEqual(text.components(separatedBy: "\n")[2], "|   |   |")
    }

    func testColumnRightKeepsAlignmentAndAddsASeparatorCell() throws {
        let (text, _) = try XCTUnwrap(TableEdit.columnRight.apply(to: table, row: 2, column: 0))
        XCTAssertEqual(text, "| Name |   | Role |\n| --- | --- | :-: |\n| Ada |   | Math |\n")
    }

    func testDeleteColumnAndRow() throws {
        XCTAssertEqual(TableEdit.deleteColumn.apply(to: table, row: 2, column: 1)?.text, "| Name |\n| --- |\n| Ada |\n")
        let (text, caret) = try XCTUnwrap(TableEdit.deleteRow.apply(to: table, row: 2, column: 1))
        XCTAssertEqual(text, "| Name | Role |\n| --- | :-: |\n")
        XCTAssertTrue((text as NSString).substring(from: caret).hasPrefix("Role"))
    }

    func testTheHeaderAndSeparatorCannotBeDeleted() {
        XCTAssertNil(TableEdit.deleteRow.apply(to: table, row: 0, column: 0))
        XCTAssertNil(TableEdit.deleteRow.apply(to: table, row: 1, column: 0))
        XCTAssertFalse(TableEdit.available(row: 0, columns: 2).contains(.deleteRow))
        XCTAssertFalse(TableEdit.available(row: 2, columns: 1).contains(.deleteColumn))
    }

    func testColumnUnderTheCaret() {
        XCTAssertEqual(TableEdit.column(in: "| Ada | Math |", at: 3), 0)
        XCTAssertEqual(TableEdit.column(in: "| Ada | Math |", at: 9), 1)
        XCTAssertEqual(TableEdit.column(in: "Ada | Math", at: 1), 0)
        XCTAssertEqual(TableEdit.column(in: "Ada | Math", at: 7), 1)
    }

    func testEscapedPipesStayInTheirCell() throws {
        let (text, _) = try XCTUnwrap(TableEdit.columnRight.apply(to: "| a \\| b | c |\n|---|---|\n", row: 0, column: 0))
        XCTAssertEqual(text, "| a \\| b |   | c |\n| --- | --- | --- |\n")
    }
}
