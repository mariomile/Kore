import XCTest
@testable import Kore_Native

/// The one block definition iPhone and Mac share (EditorCore/BlockModel,
/// BlockOps): what a block is, and the edits on it.
final class BlockModelTests: XCTestCase {
    private func line(_ text: NSString, _ needle: String) -> NSRange {
        text.lineRange(for: NSRange(location: text.range(of: needle).location, length: 0))
    }

    private func block(_ text: String, _ needle: String) -> String {
        let t = text as NSString
        return t.substring(with: BlockModel.block(at: line(t, needle), in: t))
    }

    private func apply(_ move: BlockOps.Move?, to text: String) -> String {
        guard let move else { return text }
        return (text as NSString).replacingCharacters(in: move.range, with: move.replacement)
    }

    // MARK: What a block is

    func testItemTakesItsChildren() {
        XCTAssertEqual(block("- a\n  - b\n    - c\n- d\n", "- a"), "- a\n  - b\n    - c\n")
        XCTAssertEqual(block("- a\n  - b\n- d\n", "  - b"), "  - b\n")
    }

    /// The bug both apps had: a blank line inside an item cut it short, so a
    /// move or an indent left the rest behind.
    func testBlankLineInsideItemStaysWithIt() {
        let text = "- a\n  first\n\n  after the blank\n- b\n"
        XCTAssertEqual(block(text, "- a"), "- a\n  first\n\n  after the blank\n")
    }

    func testTrailingBlankIsNotTheBlocks() {
        XCTAssertEqual(block("- a\n  - b\n\nNext\n", "- a"), "- a\n  - b\n")
    }

    func testHeadingIsItsLine() {
        XCTAssertEqual(block("## Plan\n- a\n", "## Plan"), "## Plan\n")
    }

    func testTableIsOneBlockFromAnyRow() {
        let text = "Intro\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\nAfter\n"
        let whole = "| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n"
        XCTAssertEqual(block(text, "| A"), whole)
        XCTAssertEqual(block(text, "| 3"), whole)
    }

    func testCodeFenceIsOneBlock() {
        let text = "x\n```swift\nlet a = 1\n- not a list\n```\ny\n"
        XCTAssertEqual(block(text, "- not"), "```swift\nlet a = 1\n- not a list\n```\n")
    }

    func testFenceInFrontmatterIsNotAFence() {
        let fences = BlockModel.fences(in: "---\nk: ```\n---\n```\ncode\n```\n" as NSString)
        XCTAssertEqual(fences.count, 1)
    }

    func testXCardIsOneBlock() {
        let text = "- [@kore](https://x.com/kore/status/123)\n  > the post\n- next\n"
        XCTAssertEqual(block(text, "  > the"), "- [@kore](https://x.com/kore/status/123)\n  > the post\n")
    }

    func testSubtreeEndMatchesBlock() {
        let lines = ["- a", "  one", "", "  two", "- b"]
        XCTAssertEqual(BlockModel.subtreeEnd(lines, 0), 4)
        XCTAssertEqual(BlockModel.subtreeEnd(["# H", "  x"], 0), 1)
    }

    // MARK: Move up and down

    func testMoveItemDownCarriesBlankLinedChild() {
        let text = "- a\n  first\n\n  after\n- b\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: t), to: text), "- b\n- a\n  first\n\n  after\n")
    }

    func testMoveSkipsTableWhole() {
        let text = "Top\n| A |\n|---|\n| 1 |\nBottom\n"
        let t = text as NSString
        let moved = apply(BlockOps.move(at: t.range(of: "Bottom").location, up: true, in: t), to: text)
        XCTAssertEqual(moved, "Top\nBottom\n| A |\n|---|\n| 1 |\n")
    }

    func testMoveFromInsideTableMovesTheTable() {
        let text = "Top\n| A |\n|---|\n| 1 |\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: t.range(of: "| 1").location, up: true, in: t), to: text), "| A |\n|---|\n| 1 |\nTop\n")
    }

    func testLooseListItemsSwapAndKeepTheirGap() {
        let text = "- a\n\n- b\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: t.range(of: "- b").location, up: true, in: t), to: text), "- b\n\n- a\n")
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: t), to: text), "- b\n\n- a\n")
    }

    func testParagraphsDoNotCrossABlankLine() {
        let t = "One\n\nTwo\n" as NSString
        XCTAssertNil(BlockOps.move(at: t.range(of: "Two").location, up: true, in: t))
    }

    func testItemNeverLeavesItsList() {
        let t = "Text\n- a\n" as NSString
        XCTAssertNil(BlockOps.move(at: t.range(of: "- a").location, up: true, in: t))
    }

    func testMoveKeepsCaretInBlockAndFirstNumber() {
        let text = "3. a\n4. b\n"
        let t = text as NSString
        let move = BlockOps.move(at: t.range(of: "b").location, up: true, in: t)
        XCTAssertEqual(move?.firstNumber, 3)
        XCTAssertEqual(move?.caret, 3)
    }

    func testLastLineWithoutNewline() {
        let text = "- a\n- b"
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: text as NSString), to: text), "- b\n- a")
    }

    // MARK: Indent, duplicate, copy, delete

    func testIndentCarriesChildrenAndKeepsBlankLinesBlank() {
        let text = "- a\n- b\n  c\n\n  d\n"
        let t = text as NSString
        let b = BlockModel.block(at: line(t, "- b"), in: t)
        let edit = BlockOps.indent(b, by: 1, unit: "  ", caret: b.location + 2, in: t)
        XCTAssertEqual(apply(edit, to: text), "- a\n  - b\n    c\n\n    d\n")
        XCTAssertEqual(edit.caret, b.location + 4)
    }

    func testOutdent() {
        let text = "- a\n  - b\n    c\n"
        let t = text as NSString
        let b = BlockModel.block(at: line(t, "  - b"), in: t)
        XCTAssertEqual(apply(BlockOps.indent(b, by: -1, unit: "  ", caret: b.location, in: t), to: text), "- a\n- b\n  c\n")
    }

    func testCanIndentNeedsAnItemAbove() {
        let t = "- a\n- b\nText\n" as NSString
        XCTAssertFalse(BlockModel.canIndent(line(t, "- a"), in: t))
        XCTAssertTrue(BlockModel.canIndent(line(t, "- b"), in: t))
        XCTAssertFalse(BlockModel.canIndent(line(t, "Text"), in: t))
    }

    func testDuplicateTableKeepsABlankLineBetween() {
        let t = "| A |\n|---|\n" as NSString
        let copy = BlockOps.duplicate(BlockModel.block(at: line(t, "| A"), in: t), in: t)
        XCTAssertEqual(copy.text, "\n| A |\n|---|\n")
    }

    func testCopyJoinsBlocksInOrder() {
        let t = "- a\n- b\n" as NSString
        XCTAssertEqual(BlockOps.markdown(of: [line(t, "- b"), line(t, "- a")], in: t), "- a\n- b")
    }

    func testRemovalOfLastBlockTakesItsNewline() {
        let t = "a\nb" as NSString
        XCTAssertEqual(BlockOps.removal(of: NSRange(location: 2, length: 1), in: t), NSRange(location: 1, length: 2))
    }

    // MARK: Table rows

    func testTableRowsReorderInsideTheTable() {
        let text = "| A |\n|---|\n| 1 |\n| 2 |\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.moveRow(at: line(t, "| 2"), up: true, in: t), to: text), "| A |\n|---|\n| 2 |\n| 1 |\n")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| 1"), up: true, in: t), "a row never goes above the separator")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| A"), up: false, in: t), "the header stays")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| 2"), up: false, in: t))
    }

    // MARK: Copy link

    func testCopyLinkAddsAnIdOnce() {
        let t = "- a\n- b\n" as NSString
        let first = BlockOps.linkToLine(line(t, "- b"), note: "Plan", in: t)!
        XCTAssertEqual(first.append?.at, 7)
        XCTAssertTrue(first.append!.text.hasPrefix(" ^"))
        XCTAssertTrue(first.link.hasPrefix("[[Plan#^"))
        let with = "- a\n- b ^abcd12\n" as NSString
        let again = BlockOps.linkToLine(line(with, "- b"), note: "Plan", in: with)!
        XCTAssertNil(again.append)
        XCTAssertEqual(again.link, "[[Plan#^abcd12]]")
    }

    func testCopyLinkSkipsCodeAndTables() {
        let t = "```\nx\n```\n| A |\n|---|\n" as NSString
        XCTAssertNil(BlockOps.linkToLine(line(t, "x"), note: "N", in: t))
        XCTAssertNil(BlockOps.linkToLine(line(t, "| A"), note: "N", in: t))
    }

    // MARK: Zoom and Move to note

    func testZoomShowsSectionOrBlock() {
        let text = "## Plan\n- a\n  - b\n\n  more\n## Next\n" as NSString
        XCTAssertEqual(text.substring(with: BlockModel.zoomRange(in: text, at: 0)!), "## Plan\n- a\n  - b\n\n  more\n")
        XCTAssertEqual(text.substring(with: BlockModel.zoomRange(in: text, at: text.range(of: "- a").location)!), "- a\n  - b\n\n  more\n")
    }

    func testBranchIgnoresHashInCode() {
        let text = "## A\n```\n# not a heading\n```\ntail\n## B\n" as NSString
        XCTAssertEqual(text.substring(with: BlockModel.branch(at: line(text, "## A"), in: text)), "## A\n```\n# not a heading\n```\ntail\n")
    }

    func testDateMakesATodoDueThatDay() {
        func dated(_ text: String) -> String {
            let ns = text as NSString
            let edit = BlockOps.dated(ns.lineRange(for: NSRange(location: 0, length: 0)), day: "2026-12-20", in: ns)
            return ns.replacingCharacters(in: edit.range, with: edit.replacement)
        }
        XCTAssertEqual(dated("- Call Anna\n"), "- [ ] Call Anna [[2026-12-20]]\n")
        XCTAssertEqual(dated("\t1. Call Anna\n"), "\t- [ ] Call Anna [[2026-12-20]]\n")
        XCTAssertEqual(dated("## Plan"), "- [ ] Plan [[2026-12-20]]")
        XCTAssertEqual(dated("- [x] Done [[2026-12-01]] later\n"), "- [x] Done [[2026-12-20]] later\n")
        XCTAssertEqual(dated("Plain line ^ab12cd\n"), "- [ ] Plain line [[2026-12-20]] ^ab12cd\n")
    }
}
