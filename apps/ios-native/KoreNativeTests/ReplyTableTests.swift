import XCTest
@testable import Kore_Native

/// A reply's Markdown tables, and the paragraphs around a model's steps.
final class ReplyTableTests: XCTestCase {
    private func read(_ text: String) -> (ReplyTable?, next: Int) {
        var index = 0
        let table = ReplyTable.read(text.components(separatedBy: "\n"), at: &index)
        return (table, index)
    }

    func testReadsHeaderSidesAndRows() {
        let (table, next) = read("| Tag | Notes | Advice |\n|:---|---:|:-:|\n| `type/goal` | 26 | a \\| b |\n| [[Atlas|The atlas]] | 4 |\nAfter")
        XCTAssertEqual(table, ReplyTable(header: ["Tag", "Notes", "Advice"],
                                         rows: [["`type/goal`", "26", "a | b"], ["[[Atlas|The atlas]]", "4", ""]],
                                         sides: [.leading, .trailing, .center]))
        XCTAssertEqual(next, 4, "the line after the table is left")
    }

    /// The cells are the note's own (`EditorSyntax`).
    func testCellsAreReadAsInANote() {
        XCTAssertEqual(read(#"| Path | Note |\#n|---|---|\#n| C:\\| [a\|b](https://example.com) |"#).0?.rows, [[#"C:\\"#, "[a|b](https://example.com)"]])
        XCTAssertEqual(read("| A |\n|---|\n| one<br>two |").0?.rows, [["one\ntwo"]])
    }

    func testOtherLinesWithPipesStayText() {
        for text in ["a | b", "| a | b |\n| c | d |", "| a | b |\n|---|", "Text\n---", "a | b\n---"] {
            let (table, next) = read(text)
            XCTAssertNil(table, text)
            XCTAssertEqual(next, 0)
        }
    }

    func testABlockRightAfterATableIsNoRow() {
        for next in ["- See [[Atlas|The atlas]]", "### A | B", "> a | b"] {
            XCTAssertEqual(read("| A |\n|---|\n| 1 |\n" + next).next, 3, next)
            XCTAssertEqual(read("A | B\n---|---\n1 | 2\n" + next).next, 3, next)
        }
    }

    func testWideColumnsGiveWayFirst() {
        XCTAssertEqual(ReplyTable.widths(natural: [50, 80], room: 300, least: 120), [50, 80], "room for all")
        XCTAssertEqual(ReplyTable.widths(natural: [50, 600], room: 300, least: 120), [50, 250], "the short one keeps its words")
        XCTAssertEqual(ReplyTable.widths(natural: [50, 400, 600], room: 450, least: 120), [50, 200, 200])
        XCTAssertEqual(ReplyTable.widths(natural: [200, 400, 600], room: 200, least: 120), [120, 120, 120], "then it scrolls")
    }

    func testWordsAfterAStepStartAParagraph() {
        XCTAssertEqual(ReplyWords.adding("On it.", to: "", afterStep: true), "On it.")
        XCTAssertEqual(ReplyWords.adding("Done.", to: "Looking.", afterStep: true), "Looking.\n\nDone.")
        XCTAssertEqual(ReplyWords.adding(" more", to: "Some", afterStep: false), "Some more")
        XCTAssertEqual(ReplyWords.adding("Done.", to: "Looking.\n", afterStep: true), "Looking.\n\nDone.")
        XCTAssertEqual(ReplyWords.adding("\n\nDone.", to: "Looking.\n\n", afterStep: true), "Looking.\n\nDone.")
        XCTAssertEqual(ReplyWords.adding("\n\nDone.", to: "Looking.", afterStep: true), "Looking.\n\nDone.")
    }
}
