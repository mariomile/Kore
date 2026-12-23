import XCTest
@testable import Kore_Native

/// What the last line of an answer shows while it is being written.
final class ReplyMarksTests: XCTestCase {
    private func check(_ pairs: [(String, String)], line: UInt = #line) {
        for (written, shown) in pairs { XCTAssertEqual(ReplyMarks.closed(written), shown, written, line: line) }
    }

    func testAMarkClosesFromItsFirstLetter() {
        check([("**", ""), ("The **", "The "), ("The **b", "The **b**"), ("The **bold wor", "The **bold wor**"), ("The **bold*", "The **bold**"),
               ("The **bold** w", "The **bold** w"), ("An *it", "An *it*"), ("An _it", "An _it_"), ("~~ol", "~~ol~~"), ("~~old~", "~~old~~"),
               ("***both", "***both***"), ("***both**", "***both***"), ("*a **b", "*a **b***"), ("*a **b*", "*a **b***"), ("*a **b***", "*a **b***")])
    }

    func testCodeClosesAndKeepsWhatItQuotes() {
        check([("Run `", "Run "), ("Run `git st", "Run `git st`"), ("``a`", "``a``"), ("`a*b` **c", "`a*b` **c**"), ("**Run `x", "**Run `x`**"), ("Type `**`", "Type `**`")])
    }

    func testALinkOnItsWayReadsAsItsWords() {
        check([("See [", "See "), ("See [the pl", "See the pl"), ("See [the plan]", "See the plan"), ("See [the plan](https://exa", "See the plan"),
               ("See [the plan](https://example.com) a", "See [the plan](https://example.com) a"), ("See [[Pro", "See [[Pro]]"), ("See [[Project Atlas]", "See [[Project Atlas]]"),
               ("See [[Atlas|the pl", "See [[Atlas|the pl]]"), ("See [[Atlas]] a", "See [[Atlas]] a"), ("**[the pl", "**the pl**"), ("**[", ""), ("Item [1] a", "Item [1] a")])
    }

    func testABlocksOwnMarkWaitsForItsWords() {
        check([("#", ""), ("##", ""), ("-", ""), ("*", ""), ("1.", ""), (">", ""), ("- [", ""), ("- [ ]", ""), ("---", ""), ("``", ""), ("> [!ti", ""),
               ("> [!tip]", "> [!tip]"), ("* it", "* it"), ("- **a", "- **a**"), ("## A **b", "## A **b**")])
    }

    func testOrdinarySignsStay() {
        check([("2 * 3 = 6", "2 * 3 = 6"), ("snake_case_name", "snake_case_name"), ("About ~50%", "About ~50%"), (#"A \*star"#, #"A \*star"#), ("a[0] = 1", "a[0] = 1"), ("", "")])
    }

    /// A row's last cell is the one being written.
    func testTheCellBeingWrittenClosesToo() {
        var index = 0
        let reading = ReplyTable.read(["| A | B |", "|---|---|", "| **a** | **b"], at: &index, streaming: true)
        guard case .table(let table)? = reading else { return XCTFail("a table") }
        XCTAssertEqual(table.rows, [["**a**", "**b**"]])
    }
}
