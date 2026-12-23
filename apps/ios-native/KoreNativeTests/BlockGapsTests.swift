import XCTest
@testable import Kore_Native

/// The room between blocks, as Tauri reads it (Meowdown appendGapParagraphs):
/// K blank lines between two blocks are one break and K-1 empty lines; the
/// rule both Native editors draw and type by (BlockGaps).
final class BlockGapsTests: XCTestCase {
    private func lines(_ text: NSString) -> [NSRange] {
        var out: [NSRange] = [], at = 0
        while at < text.length { let l = text.lineRange(for: NSRange(location: at, length: 0)); out.append(l); at = NSMaxRange(l) }
        return out
    }

    /// Which of the note's lines are drawn as the gap alone.
    private func breaks(_ s: String) -> [Int] {
        let text = s as NSString
        return lines(text).enumerated().compactMap { i, l in BlockGaps.isBlank(text, l) && BlockGaps.isBreak(l, in: text) ? i : nil }
    }

    func testOneBlankLineBetweenBlocksIsTheBreakAndTheRestShow() {
        XCTAssertEqual(breaks("a\n\nb\n"), [1], "one blank line: only the break")
        XCTAssertEqual(breaks("a\n\n\nb\n"), [1], "two: the break and one empty line")
        XCTAssertEqual(breaks("a\n\n\n\nb"), [1], "three: the break and two empty lines")
        XCTAssertEqual(breaks("- a\n  \n- b"), [1], "a line of spaces is blank too")
    }

    func testBlankLinesBeforeTheFirstBlockOrAfterTheLastAllShow() {
        XCTAssertEqual(breaks("\n\na\n"), [])
        XCTAssertEqual(breaks("a\n\n\n"), [])
        XCTAssertEqual(breaks("a\n\n"), [])
    }

    /// A plain Return between two blocks (a list item's Return makes the
    /// next item first, before this rule).
    func testReturnBetweenTwoBlocksWritesTheEmptyLineItShows() {
        let prose = "para\nnext" as NSString
        XCTAssertTrue(BlockGaps.returnWritesTwo(at: 4, in: prose), "at a block's end with one right under")
        XCTAssertTrue(BlockGaps.returnWritesTwo(at: 5, in: prose), "at a block's start with one right above")
        XCTAssertFalse(BlockGaps.returnWritesTwo(at: 2, in: prose), "in the middle a line splits")
        XCTAssertFalse(BlockGaps.returnWritesTwo(at: 4, in: "para\n\nnext" as NSString), "a break is already there")
        XCTAssertFalse(BlockGaps.returnWritesTwo(at: 4, in: "para" as NSString), "nothing under it")
        XCTAssertFalse(BlockGaps.returnWritesTwo(at: 7, in: "```\ncode\nmore\n```" as NSString), "code keeps one newline")
        XCTAssertTrue(BlockGaps.returnWritesTwo(at: 12, in: "```\ncode\n```\nnext" as NSString), "after the closing fence the block ends")
        // After the two newlines the caret's line is an empty line that shows.
        let after = "para\n\n\nnext" as NSString
        XCTAssertEqual(breaks(after as String), [1])
    }

    /// Return on an empty item between two blocks leaves an empty line, not a break.
    func testEmptyingAnItemBetweenBlocksKeepsItsLine() {
        let text = "- a\n- \n- b" as NSString
        XCTAssertTrue(BlockGaps.emptyingLeavesBreak(NSRange(location: 4, length: 3), in: text))
        XCTAssertFalse(BlockGaps.emptyingLeavesBreak(NSRange(location: 4, length: 2), in: "- a\n- " as NSString), "the note's end: it shows anyway")
    }

    /// Return at the very end of an X card starts the next item under it.
    func testReturnAtACardsEndStartsTheNextItem() {
        let text = "- **Sahil Bloom** [@SahilBloom](https://x.com/SahilBloom) [19 Dec 2025](https://x.com/SahilBloom/status/2) [[X posts]]\n\n  > So much of success\n- next" as NSString
        let end = text.range(of: "success").location + 7
        XCTAssertEqual(BlockGaps.returnLeavingCard(at: end, in: text), "\n- ")
        XCTAssertNil(BlockGaps.returnLeavingCard(at: end - 3, in: text), "inside the post's words")
        let folded = NSMutableString(string: text as String)
        folded.replaceCharacters(in: NSRange(location: 0, length: 1), with: "+")
        XCTAssertEqual(BlockGaps.returnLeavingCard(at: end, in: folded), "\n- ", "a folded card's next item starts open")
        let nested = "- Links\n  - [@ada](https://x.com/ada/status/3) [[X posts]]\n    > words" as NSString
        XCTAssertEqual(BlockGaps.returnLeavingCard(at: nested.length, in: nested), "\n  - ")
    }

    func testReturnInALinksClosingSyntaxActsAfterTheLink() {
        let text = "- [@a](https://x.com/a/status/1) [[X posts]]\nnext" as NSString
        let end = text.range(of: "\n").location
        XCTAssertEqual(BlockGaps.returnCaret(at: end - 1, in: text), end, "between the ]]")
        XCTAssertEqual(BlockGaps.returnCaret(at: end - 2, in: text), end, "before the ]]")
        XCTAssertEqual(BlockGaps.returnCaret(at: end - 4, in: text), end - 4, "inside the name it splits as typed")
        let md = "see [site](https://a.io)" as NSString
        XCTAssertEqual(BlockGaps.returnCaret(at: md.range(of: "](").location + 3, in: md), md.length)
        XCTAssertEqual(BlockGaps.returnCaret(at: 2, in: md), 2)
        let code = "```\nif [[ $a == b ]]\nfi\n```" as NSString
        XCTAssertEqual(BlockGaps.returnCaret(at: code.range(of: "]]").location, in: code), code.range(of: "]]").location, "code splits as typed")
        let mid = "[[A]] and more" as NSString
        XCTAssertEqual(BlockGaps.returnCaret(at: 4, in: mid), 5, "mid-line, Return acts right after the link")
        XCTAssertEqual(BlockGaps.returnCaret(at: 3, in: mid), 5, "before the ]] too")
        XCTAssertEqual(BlockGaps.returnCaret(at: 7, in: mid), 7, "after the link it splits as typed")
    }

    func testReturnOnAFinishedLinksNameLeavesTheLink() {
        let text = "- see [[X posts]]\n" as NSString
        let end = text.range(of: "]]").location
        XCTAssertTrue(BlockGaps.caretEndsLinkName(at: end, in: text) { $0 == "X posts" })
        XCTAssertFalse(BlockGaps.caretEndsLinkName(at: end, in: text) { _ in false }, "a name no note has is still a query")
        XCTAssertFalse(BlockGaps.caretEndsLinkName(at: end - 2, in: text) { _ in true }, "inside the name")
        let typing = "[[X po" as NSString
        XCTAssertFalse(BlockGaps.caretEndsLinkName(at: typing.length, in: typing) { _ in true }, "no ]] yet")
    }
}
