import XCTest
@testable import Kore_Native

/// A reply's Markdown tables, and the paragraphs around a model's steps.
final class ReplyTableTests: XCTestCase {
    private func read(_ text: String, streaming: Bool = false) -> (ReplyTable.Reading?, next: Int) {
        var index = 0
        let reading = ReplyTable.read(text.components(separatedBy: "\n"), at: &index, streaming: streaming)
        return (reading, index)
    }

    func testReadsHeaderSidesAndRows() {
        let (reading, next) = read("| Tag | Notes | Advice |\n|:---|---:|:-:|\n| `type/goal` | 26 | a \\| b |\n| [[Atlas|The atlas]] | 4 |\nAfter")
        XCTAssertEqual(reading, .table(ReplyTable(header: ["Tag", "Notes", "Advice"],
                                                  rows: [["`type/goal`", "26", "a | b"], ["[[Atlas|The atlas]]", "4", ""]],
                                                  sides: [.leading, .trailing, .center])))
        XCTAssertEqual(next, 4, "the line after the table is left")
    }

    func testOtherLinesWithPipesStayText() {
        for text in ["a | b", "| a | b |\n| c | d |", "| a | b |\n|---|", "Text\n---", "a | b\n---"] {
            let (reading, next) = read(text)
            XCTAssertNil(reading, text)
            XCTAssertEqual(next, 0)
        }
    }

    func testAHeadStillArrivingIsHeldBack() {
        for text in ["|", "| Type | No", "| Type | Notes |\n", "| Type | Notes |\n|--", "| Type | Notes |\n|---|"] {
            XCTAssertEqual(read(text, streaming: true).0, .arriving, text)
            XCTAssertNil(read(text).0, "a finished answer shows it as written: \(text)")
        }
        XCTAssertEqual(read("| Type | Notes |\n|---|---:|\n| Bo", streaming: true).0,
                       .table(ReplyTable(header: ["Type", "Notes"], rows: [["Bo", ""]], sides: [.leading, .trailing])))
        XCTAssertEqual(read("| Tag | See |\n|---|---|\n| a | [[Atlas|At", streaming: true).0,
                       .table(ReplyTable(header: ["Tag", "See"], rows: [["a", "[[Atlas|At]]"]], sides: [.leading, .leading])),
                       "a link on its way is that link already, in its cell")
        XCTAssertEqual(read("Type | Notes\n---|", streaming: true).0, .arriving, "without outer pipes")
        XCTAssertNil(read("| not a table |\nmore words", streaming: true).0)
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
