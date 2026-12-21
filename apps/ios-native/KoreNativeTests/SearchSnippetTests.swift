import XCTest
@testable import Kore_Native

/// The words a search row shows under its title (U+0001 marks a match).
final class SearchSnippetTests: XCTestCase {
    func testAHitOnlyInTheTitleKeepsThePreview() {
        XCTAssertNil(SearchSnippet.bodyWords("\u{1}Ada Lovelace\n\n- Type: #person\n\nLeads the design", title: "Ada Lovelace"))
        XCTAssertNil(SearchSnippet.bodyWords("Ada \u{1}Lovelace Type: #person", title: "Ada Lovelace"))
    }

    func testABodyHitLeavesThePropertyLineOut() {
        XCTAssertEqual(SearchSnippet.bodyWords("Ada Lovelace\n\n- Type: #person\n\nLeads design on Project \u{1}Atlas. Likes", title: "Ada Lovelace"),
                       "Leads design on Project Atlas. Likes")
        XCTAssertEqual(SearchSnippet.bodyWords("Ada Lovelace Likes short \u{1}meetings.", title: "Ada Lovelace"), "Likes short meetings.")
        XCTAssertEqual(SearchSnippet.bodyWords("…the design of \u{1}Atlas.", title: "Ada Lovelace"), "…the design of Atlas.")
    }

    /// Asset words and properties come after the note's, on lines of their own.
    func testWordsOnSeveralLinesReadAsOne() {
        XCTAssertEqual(SearchSnippet.bodyWords("Weekly notes\nstatus \u{1}active", title: "Ada"), "Weekly notes status active")
        XCTAssertEqual(SearchSnippet.bodyWords("Ada\nstatus  \u{1}active", title: "Ada"), "status active")
    }

    func testAMatchRightAfterTheTitleStaysAMatch() {
        XCTAssertEqual(SearchSnippet.bodyWords("Ada Lovelace\u{1}Ada again", title: "Ada Lovelace"), "Ada again")
    }

    /// The index keeps the words on one line: filing goes word by word.
    func testAFlattenedBodyLeavesThePropertyOut() {
        XCTAssertEqual(SearchSnippet.bodyWords("Ada Lovelace Type: #person Leads design on Project \u{1}Atlas. Likes", title: "Ada Lovelace"),
                       "Leads design on Project Atlas. Likes")
        XCTAssertEqual(SearchSnippet.bodyWords("…small teams. #project #atlas Next Write the \u{1}pricing page", title: "Project Atlas"),
                       "…small teams. Next Write the pricing page")
    }

    func testAHitInATagLineAloneKeepsThePreview() {
        XCTAssertNil(SearchSnippet.bodyWords("Ada Lovelace\n\n- Type: #\u{1}person\n\nLeads design", title: "Ada Lovelace"))
    }
}
