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

    /// What stays after the blocks holding `lines` are deleted together.
    private func without(_ lines: String..., in text: String) -> String {
        let ns = text as NSString
        let gone = BlockOps.removals(of: lines.map { BlockModel.block(at: ns.lineRange(for: ns.range(of: $0)), in: ns) }, in: ns)
        return gone.reversed().reduce(ns) { $0.replacingCharacters(in: $1, with: "") as NSString } as String
    }

    func testABlockTakenOutLeavesNoEmptyLine() {
        XCTAssertEqual(without("B", in: "A\n\nB\n\nC\n"), "A\n\nC\n", "one break stays between its neighbours")
        XCTAssertEqual(without("B", in: "# T\n\nB\n\nC\n"), "# T\n\nC\n", "right under the title")
        XCTAssertEqual(without("B", in: "---\ntags: [a]\n---\n\nB\n\nC\n"), "---\ntags: [a]\n---\n\nC\n")
        XCTAssertEqual(without("A", in: "A\n\nB\n"), "B\n", "the first")
        XCTAssertEqual(without("B", in: "A\n\nB\n"), "A\n", "the last")
        XCTAssertEqual(without("B", in: "A\n\nB"), "A", "the last with no newline")
        XCTAssertEqual(without("A", in: "A\n"), "")
        // The empty lines the person put there stay.
        XCTAssertEqual(without("B", in: "A\n\n\nB\n\nC\n"), "A\n\n\nC\n")
        // Blocks that touch keep the one break they had.
        XCTAssertEqual(without("- b", in: "- a\n- b\n\nC\n"), "- a\n\nC\n")
        XCTAssertEqual(without("- b", in: "A\n\n- b\n- c\n"), "A\n\n- c\n")
        XCTAssertEqual(without("- b", in: "- a\n- b\n- c\n"), "- a\n- c\n")
    }

    func testBlocksTakenOutTogetherLeaveNoEmptyLine() {
        XCTAssertEqual(without("B", "C", in: "A\n\nB\n\nC\n\nD\n"), "A\n\nD\n")
        XCTAssertEqual(without("C", "D", in: "A\n\nB\n\nC\n\nD"), "A\n\nB")
        XCTAssertEqual(without("A", "C", in: "A\n\nB\n\nC\n"), "B\n")
        XCTAssertEqual(without("A", "B", in: "A\n\nB"), "")
        XCTAssertEqual(without("A", "B", in: "A\n\nB\n\nC\n"), "C\n")
        XCTAssertEqual(without("- b", "- c", in: "A\n\n- b\n- c\n\nD\n"), "A\n\nD\n", "items that touch")
        XCTAssertEqual(without("A", "B", in: "A\n\n\nB\n\nC\n"), "C\n")
    }

    /// `text` once the blocks holding `lines` are dropped at the start of the
    /// line holding `target`, or at the end of the text; nil when they stay.
    private func dropping(_ lines: String..., before target: String?, in text: String) -> String? {
        let ns = text as NSString
        let blocks = lines.map { BlockModel.block(at: ns.lineRange(for: ns.range(of: $0)), in: ns) }
        let place = target.map { ns.lineRange(for: ns.range(of: $0)).location } ?? ns.length
        guard let move = BlockOps.relocate(blocks, to: place, in: ns) else { return nil }
        let result = ns.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
        for (start, line) in zip(move.starts, lines) {
            XCTAssertTrue(result.substring(from: start).hasPrefix(line), "\(line) starts at \(start) of \(result.debugDescription)")
        }
        return result as String
    }

    func testABlockDraggedKeepsOneBreakOnEachSide() {
        let text = "A\n\nB\n\nC\n\nD\n"
        XCTAssertEqual(dropping("B", before: "D", in: text), "A\n\nC\n\nB\n\nD\n")
        XCTAssertEqual(dropping("C", before: "B", in: text), "A\n\nC\n\nB\n\nD\n")
        XCTAssertEqual(dropping("A", before: nil, in: text), "B\n\nC\n\nD\n\nA\n")
        XCTAssertEqual(dropping("D", before: "A", in: text), "D\n\nA\n\nB\n\nC\n")
        XCTAssertEqual(dropping("C", before: "A", in: "A\n\nB\n\nC"), "C\n\nA\n\nB", "with no final newline")
        XCTAssertEqual(dropping("A", before: nil, in: "A\n\nB"), "B\n\nA")
        XCTAssertNil(dropping("B", before: "C", in: text), "right where it is")
        XCTAssertEqual(dropping("C", before: "B", in: "---\ntags: [a]\n---\nB\n\nC\n"), "---\ntags: [a]\n---\nC\n\nB\n")
        // A drop on the blank line itself, right under the block above it.
        let ns = text as NSString
        XCTAssertEqual(BlockOps.relocate([NSRange(location: 3, length: 2)], to: 8, in: ns).map { ns.replacingCharacters(in: $0.edit.range, with: $0.edit.replacement) },
                       "A\n\nC\n\nB\n\nD\n")
    }

    /// The first block stands right under the properties, or a heading: it
    /// is apart all the same, and never lands glued to the words over it.
    func testABlockUnderThePropertiesOrAHeadingStandsApart() {
        let properties = "---\ntags: [a]\n---\n"
        XCTAssertEqual(dropping("A", before: nil, in: properties + "A\n\nB\n\nC\n"), properties + "B\n\nC\n\nA\n")
        XCTAssertEqual(dropping("A", before: "C", in: properties + "A\n\nB\n\nC\n"), properties + "B\n\nA\n\nC\n")
        XCTAssertEqual(dropping("A", before: nil, in: "# H\nA\n\nB\n\nC\n"), "# H\n\nB\n\nC\n\nA\n")
        XCTAssertEqual(dropping("C", before: "A", in: "# H\nA\n\nB\n\nC\n"), "# H\nC\n\nA\n\nB\n")
    }

    func testBlocksGoWithNoEmptyLineAndThePersonsWordsUnderAPostStay() {
        func left(_ words: [String], in text: String) -> String {
            let ns = text as NSString
            return PostBlock.removals(of: words.map { BlockModel.block(at: ns.lineRange(for: ns.range(of: $0)), in: ns) }, in: ns)
                .reversed().reduce(ns) { $0.replacingCharacters(in: $1.range, with: $1.replacement) as NSString } as String
        }
        XCTAssertEqual(left(["B"], in: "A\n\nB\n\nC\n"), "A\n\nC\n")
        XCTAssertEqual(left(["B", "C"], in: "A\n\nB\n\nC\n\nD\n"), "A\n\nD\n")
    }

    func testItemsAndLinesThatTouchStayTogetherWhenDragged() {
        XCTAssertEqual(dropping("- c", before: "- b", in: "- a\n- b\n- c\n"), "- a\n- c\n- b\n")
        XCTAssertEqual(dropping("- a", before: nil, in: "- a\n- b\n- c"), "- b\n- c\n- a")
        XCTAssertEqual(dropping("a", before: nil, in: "a\nb\nc"), "b\nc\na")
        XCTAssertEqual(dropping("- x", before: "- b", in: "- a\n- b\n\nP\n\n- x\n"), "- a\n- x\n- b\n\nP\n", "an item on its own joins the list")
        XCTAssertEqual(dropping("P", before: "- b", in: "- a\n- b\n\nP\n"), "- a\n\nP\n\n- b\n", "a paragraph never reads as the item above it")
        XCTAssertEqual(dropping("- a", before: nil, in: "- a\n\t- one\n- b\n"), "- b\n- a\n\t- one\n", "with its children")
    }

    func testBlocksDraggedTogetherLandInOrder() {
        let text = "A\n\nB\n\nC\n\nD\n"
        XCTAssertEqual(dropping("A", "C", before: nil, in: text), "B\n\nD\n\nA\n\nC\n")
        XCTAssertEqual(dropping("B", "D", before: "A", in: text), "B\n\nD\n\nA\n\nC\n")
        XCTAssertEqual(dropping("- a", "- c", before: nil, in: "- a\n- b\n- c\n- d"), "- b\n- d\n- a\n- c")
        XCTAssertNil(dropping("B", "C", before: "D", in: text))
        XCTAssertEqual(dropping("- a", "\t- one", before: nil, in: "- a\n\t- one\n- b\n"), "- b\n- a\n\t- one\n", "a child in its picked parent")
    }

    /// Whatever the note, a drag or a delete keeps every other line, in order.
    func testDragsAndDeletesLoseNoLine() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["A", "B", "- a", "\t- b", "> q", "# H", "", "", ""]
        let words = { (text: String) in text.components(separatedBy: "\n").filter { !BlockModel.isBlank($0) } }
        for _ in 0..<2000 {
            let lines = (0..<Int.random(in: 1...8, using: &random)).enumerated().map { index, _ in
                let piece = pieces.randomElement(using: &random)!
                return piece.isEmpty ? "" : piece + "\(index)"
            }
            let text = lines.joined(separator: "\n") + (Bool.random(using: &random) ? "\n" : "")
            let ns = text as NSString
            let blocks = BlockModel.blocks(in: NSRange(location: 0, length: ns.length), of: ns) { line in
                BlockModel.isBlank(ns.substring(with: line)) ? nil : BlockModel.block(at: line, in: ns)
            }
            let picked = blocks.filter { _ in Int.random(in: 0..<3, using: &random) == 0 }
            guard !picked.isEmpty else { continue }
            let taken = picked.flatMap { words(ns.substring(with: $0)) }
            let stay = words(text).filter { !taken.contains($0) }
            let left = BlockOps.removals(of: picked, in: ns).reversed().reduce(ns) { $0.replacingCharacters(in: $1, with: "") as NSString }
            XCTAssertEqual(words(left as String), stay, "deleting \(taken) from \(text.debugDescription)")
            let target = (blocks.map(\.location) + [ns.length]).randomElement(using: &random)!
            guard let move = BlockOps.relocate(picked, to: target, in: ns) else { continue }
            let moved = ns.replacingCharacters(in: move.edit.range, with: move.edit.replacement)
            XCTAssertEqual(words(moved).filter { !taken.contains($0) }, stay, "dragging \(taken) in \(text.debugDescription)")
            XCTAssertEqual(words(moved).filter { taken.contains($0) }, taken, "dragging \(taken) in \(text.debugDescription)")
        }
    }

    func testTheCaretLeavesTheBreakABlockLeft() {
        let left = "A\n\nC\n" as NSString
        XCTAssertEqual(BlockGaps.caret(afterRemovalAt: 2, in: left), 3)
        XCTAssertEqual(BlockGaps.caret(afterRemovalAt: 3, in: left), 3)
        XCTAssertEqual(BlockGaps.caret(afterRemovalAt: 2, in: "A\n" as NSString), 2)
        XCTAssertEqual(BlockGaps.caret(afterRemovalAt: 9, in: "" as NSString), 0)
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
        let folded = NSMutableString(string: text)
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
