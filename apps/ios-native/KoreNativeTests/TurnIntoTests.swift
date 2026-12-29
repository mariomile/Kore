import XCTest
@testable import Kore_Native

/// Turn into on a list's items and on what stands under them: the one rule
/// iPhone and Mac share (`BlockOps.retyped`, `remarked`).
final class TurnIntoTests: XCTestCase {
    private func turn(_ needle: String, _ prefix: String, keepIndent: Bool = false, in text: String) -> String {
        edited(text, BlockOps.retyped(line(needle, in: text), prefix: prefix, keepIndent: keepIndent, in: text as NSString))
    }

    private func line(_ needle: String, in text: String) -> NSRange {
        (text as NSString).lineRange(for: (text as NSString).range(of: needle))
    }

    private func edited(_ text: String, _ edit: BlockOps.Edit) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    /// Made a heading, an item that holds something still holds it.
    func testAnItemThatHoldsSomethingBecomesATitleInItsPlace() {
        XCTAssertEqual(turn("Plan", "## ", in: "- Plan\n  - one\n- Next\n"), "- ## Plan\n  - one\n- Next\n")
        XCTAssertEqual(turn("Plan", "# ", in: "- Plan\n\n  words\n"), "- # Plan\n\n  words\n")
        XCTAssertEqual(turn("Plan", "## ", in: "+ Plan\n  - one\n"), "+ ## Plan\n  - one\n", "folded, it stays so")
        XCTAssertEqual(turn("Plan", "## ", in: "1. Plan\n   - one\n"), "1. ## Plan\n   - one\n")
        XCTAssertEqual(turn("Plan", "## ", in: "- [x] Plan\n  - one\n"), "- [x] ## Plan\n  - one\n")
        XCTAssertEqual(turn("one", "## ", in: "- Plan\n\t- one\n\t\t- two\n"), "- Plan\n\t- ## one\n\t\t- two\n")
    }

    func testAnItemWithNothingUnderItBecomesAHeading() {
        XCTAssertEqual(turn("Plan", "## ", in: "- Plan\n- Next\n"), "## Plan\n- Next\n")
        XCTAssertEqual(turn("Plan", "## ", in: "- Plan\n\nwords\n"), "## Plan\n\nwords\n")
    }

    func testAnItemThatIsATitleTakesAnotherKind() {
        let text = "- ## Plan\n  - one\n"
        XCTAssertEqual(turn("Plan", "### ", in: text), "- ### Plan\n  - one\n")
        XCTAssertEqual(turn("Plan", "- ", keepIndent: true, in: text), "- Plan\n  - one\n")
        XCTAssertEqual(turn("Plan", "- [ ] ", keepIndent: true, in: text), "- [ ] ## Plan\n  - one\n", "another kind of item, the same title")
        XCTAssertEqual(turn("Plan", "1. ", keepIndent: true, in: text), "1. ## Plan\n  - one\n")
        XCTAssertEqual(turn("Plan", "- ", keepIndent: true, in: "  - [x] ## Plan\n"), "  - ## Plan\n")
        XCTAssertEqual(turn("Plan", "", keepIndent: true, in: text), "Plan\n  - one\n")
        XCTAssertEqual(turn("Plan", "### ", in: "- ## Plan\n"), "- ### Plan\n", "with nothing under it yet")
    }

    /// What stands under an item stays there, whatever it becomes.
    func testWhatIsUnderAnItemStaysUnderIt() {
        let text = "- a\n\n  words\n"
        XCTAssertEqual(turn("words", "## ", in: text), "- a\n\n  ## words\n")
        XCTAssertEqual(turn("words", "> ", in: text), "- a\n\n  > words\n")
        XCTAssertEqual(turn("words", "", in: "- a\n\n  ## words\n"), text)
        XCTAssertEqual(turn("b", "## ", in: "- a\n  - b\n"), "- a\n  ## b\n")
        XCTAssertEqual(turn("words", "## ", in: "a\n\n  words\n"), "a\n\n## words\n", "set in under no item")
    }

    /// A box ticked, a bullet taken off: the title stays one.
    func testAnItemsMarkChangesAlone() {
        func remarked(_ mark: String, _ text: String) -> String { edited(text, BlockOps.remarked(line("Plan", in: text), item: mark, in: text as NSString)) }
        XCTAssertEqual(remarked("- [x] ", "\t- [ ] ## Plan\n"), "\t- [x] ## Plan\n")
        XCTAssertEqual(remarked("", "- ## Plan\n"), "## Plan\n")
        XCTAssertEqual(remarked("- [x] ", "- [ ] Plan\n"), "- [x] Plan\n")
        XCTAssertEqual(remarked("", "Plan"), "Plan")
    }
}
