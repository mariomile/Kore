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
        let last = blocks.max { $0.location < $1.location }.map(ns.substring(with:))?.trimmingCharacters(in: .newlines) ?? ""
        let landed = result.substring(with: move.landed)
        XCTAssertEqual(move.landed.location, move.starts.first)
        XCTAssertTrue(landed.hasSuffix(last) || landed.hasSuffix(last + "\n"), "\(landed.debugDescription) ends with \(last)")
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

    /// A block of another note lands as one of this note does.
    func testABlockOfAnotherNoteStandsApart() {
        func landing(_ piece: String, before words: String?, in text: String) -> String {
            let ns = text as NSString, at = words.map { ns.range(of: $0).location } ?? ns.length
            let landed = BlockOps.setDown(piece, at: at, in: ns)
            XCTAssertTrue((landed.text as NSString).substring(from: landed.start).trimmingCharacters(in: .whitespaces).hasPrefix(piece.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")[0]), "starts at \(landed.start) of \(landed.text.debugDescription)")
            return landed.text
        }
        XCTAssertEqual(landing("New\n", before: "B", in: "A\n\nB\n"), "A\n\nNew\n\nB\n")
        XCTAssertEqual(landing("New", before: nil, in: "A\n\nB\n"), "A\n\nB\n\nNew\n")
        XCTAssertEqual(landing("New\n", before: nil, in: "A"), "A\n\nNew\n")
        XCTAssertEqual(landing("New\n", before: nil, in: ""), "New\n")
        XCTAssertEqual(landing("New\n", before: "A", in: "# H\nA\n"), "# H\nNew\n\nA\n")
        XCTAssertEqual(landing("- new\n  - under\n", before: "- b", in: "- a\n- b\n"), "- a\n- new\n  - under\n- b\n")
        XCTAssertEqual(landing("  - new\n", before: nil, in: "- a\n- b\n"), "- a\n- b\n  - new\n")
        XCTAssertEqual(landing("- new\n", before: nil, in: "- a\n- b"), "- a\n- b\n- new\n")
        XCTAssertEqual(landing("- new\n", before: "- b", in: "- a\n- b"), "- a\n- new\n- b", "the last line ends as it did")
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
        let post = "- [@ada](https://x.com/ada/status/1)\n\n  > Said.\n"
        XCTAssertEqual(left(["- [@ada]"], in: "A\n\n\(post)\n  Mine.\n\nC\n"), "A\n\nMine.\n\nC\n")
        XCTAssertEqual(left(["A", "- [@ada]", "C"], in: "A\n\n\(post)\n  Mine.\n\nC\n\nD\n"), "Mine.\n\nD\n", "between two that go")
    }

    func testItemsAndLinesThatTouchStayTogetherWhenDragged() {
        XCTAssertEqual(dropping("- c", before: "- b", in: "- a\n- b\n- c\n"), "- a\n- c\n- b\n")
        XCTAssertEqual(dropping("- a", before: nil, in: "- a\n- b\n- c"), "- b\n- c\n- a")
        XCTAssertEqual(dropping("a", before: nil, in: "a\nb\nc"), "b\nc\na")
        XCTAssertEqual(dropping("- x", before: "- b", in: "- a\n- b\n\nP\n\n- x\n"), "- a\n- x\n- b\n\nP\n", "an item on its own joins the list")
        XCTAssertEqual(dropping("P", before: "- b", in: "- a\n- b\n\nP\n"), "- a\n\nP\n\n- b\n", "a paragraph never reads as the item above it")
        XCTAssertEqual(dropping("- a", before: nil, in: "- a\n\t- one\n- b\n"), "- b\n- a\n\t- one\n", "with its children")
    }

    /// Markdown runs an item, a quote and a table on through the words right
    /// under them: an empty line keeps what lands there a block of its own.
    func testWordsNeverLandRightUnderWhatWouldTakeThemIn() {
        XCTAssertEqual(dropping("- a", before: "P", in: "- a\n- b\n\nP\n"), "- b\n- a\n\nP\n", "beside its list")
        XCTAssertEqual(dropping("- a", before: "Q", in: "- a\n- b\n\nP\n\nQ\n"), "- b\n\nP\n\n- a\n\nQ\n", "an item from a list")
        XCTAssertEqual(dropping("- b", before: "P", in: "- a\n- b\n\n# H\nP\n"), "- a\n\n# H\n- b\n\nP\n", "right under a heading")
        XCTAssertEqual(dropping("- a", before: "P", in: "- a\n\t- one\n- b\n\n# H\nP"), "- b\n\n# H\n- a\n\t- one\n\nP", "with its children")
        XCTAssertEqual(dropping("P", before: "- b", in: "# H\nP\n- a\n- b\n"), "# H\n- a\n\nP\n- b\n", "words among the items")
        XCTAssertEqual(dropping("P", before: nil, in: "# H\nP\n> q\n"), "# H\n> q\n\nP\n", "words under a quote")
        XCTAssertEqual(dropping("P", before: nil, in: "# H\nP\n| a |\n|---|\n"), "# H\n| a |\n|---|\n\nP\n", "words under a table")
        XCTAssertEqual(dropping("- b", before: "## K", in: "- a\n- b\n\n# H\n## K\n"), "- a\n\n# H\n- b\n## K\n", "a heading stands on its own")
        XCTAssertNil(dropping("- b", before: "P", in: "- a\n- b\n\nP\n"), "the end of its list")
        XCTAssertNil(dropping("- b", before: "P", in: "- a\n- b\nP\n"), "right where it is nothing is written")
    }

    /// The same from the keys that move a block up and down.
    func testWordsMovedPastATableStandApartFromIt() {
        let text = "# H\nP\n| a |\n|---|\n" as NSString
        let move = BlockOps.move(at: 4, up: false, in: text)
        XCTAssertEqual(move.map { text.replacingCharacters(in: $0.range, with: $0.replacement) }, "# H\n| a |\n|---|\n\nP\n")
        XCTAssertEqual(move?.caret, 17)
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

    func testBlankLinesBeforeTheFirstBlockAllShow() {
        XCTAssertEqual(breaks("\n\na\n"), [])
    }

    /// What is under the caret's line never decides what is drawn above it.
    func testTheBreakAfterTheLastBlockIsTheOneItWillBe() {
        XCTAssertEqual(breaks("a\n\n\n"), [1])
        XCTAssertEqual(breaks("a\n\n\nb"), [1], "the same with a letter on the last line")
        XCTAssertEqual(breaks("a\n  "), [], "a last line of spaces is the caret's own")
    }

    /// A plain Return (a list item's Return makes the next item first).
    func testReturnGoesOneLineDown() {
        for (before, after, why) in [
            ("para|\nnext", "para\n\n|\nnext", "at a block's end with one right under"),
            ("para\n|next", "para\n\n\n|next", "at a block's start with one right above"),
            ("pa|ra\nnext", "pa\n|ra\nnext", "in the middle a line splits"),
            ("para|\n\nnext", "para\n\n|\nnext", "a break is already there: the caret goes past it"),
            ("para|", "para\n|", "nothing under it"),
            ("para\n|", "para\n\n\n|", "the empty line under a block stays empty"),
            ("para\n\n|", "para\n\n\n|", "past the break one is enough"),
            ("|", "\n|", "an empty note"),
            ("```\ncode|\nmore\n```", "```\ncode\n|\nmore\n```", "code keeps one newline"),
            ("```\ncode\n|", "```\ncode\n\n|", "a fence still open too"),
            ("```\ncode\n```|\nnext", "```\ncode\n```\n\n|\nnext", "after the closing fence the block ends"),
            ("---\na: 1|\n---\nnext", "---\na: 1\n|\n---\nnext", "so do the properties"),
        ] {
            var page = GapPage(before)
            page.write(BlockGaps.returning(at: page.caret, in: page.text))
            XCTAssertEqual(page.marked, after, why)
        }
    }

    /// Return on an empty item, or Backspace at its marker.
    func testAnEmptiedItemKeepsItsLine() {
        for (before, after, why) in [
            ("- a\n[- ]\n- b", "- a\n\n|\n- b", "between two items"),
            ("- a\n[- ]", "- a\n\n|", "at the note's end what is typed next is no longer more of the item"),
            ("- a\n[- ]\n\nb", "- a\n\n|\nb", "a break under it is there already"),
            ("[- ]\n\nb", "|\nb", "the break under the first line would show"),
            ("[- ]", "|", "alone"),
            ("- a\n[- ]b", "- a\n|b", "words are left"),
        ] {
            let marker = NSRange(location: (before as NSString).range(of: "[").location, length: 2)
            var page = GapPage(before.replacingOccurrences(of: "[- ]", with: "- |"))
            page.write(BlockGaps.emptying(marker, marker: true, in: page.text))
            XCTAssertEqual(page.marked, after, why)
        }
    }

    func testBackspaceOverABreakGoesToTheBlockAbove() {
        for (before, after, why) in [
            ("- a\n\n|", "- a|", "an empty line under the last block"),
            ("- a\n\n|\n- b", "- a|\n- b", "between two items"),
            ("a\n\n|\nb", "a|\n\nb", "two paragraphs stay two"),
            ("a\n\n|\n\nb", "a|\n\n\nb", "the other empty line stays"),
            ("a\n\n|\n## b", "a|\n\n## b", "the blank line over a heading stays"),
            ("a\n\n|\n", "a|\n\n", "and the one at the note's end"),
            ("a\n|\n\nb", "a|\n\n\nb", "on the break itself only the caret moves"),
            ("a\n\n|b", "a|b", "words join the paragraph above in one key"),
        ] {
            var page = GapPage(before)
            page.backspace()
            XCTAssertEqual(page.marked, after, why)
        }
        for (note, why) in [("```\nx\n```\n\n|", "code"), ("| a |\n|---|\n\n|b", "a table"), ("---\na: 1\n---\n\n|", "the properties")] {
            let at = (note as NSString).range(of: "|", options: .backwards).location
            let text = (note as NSString).replacingCharacters(in: NSRange(location: at, length: 1), with: "") as NSString
            XCTAssertNil(BlockGaps.change(NSRange(location: at - 1, length: 1), typing: "", selection: NSRange(location: at, length: 0), in: text), "\(why) takes no words at its end")
        }
    }

    /// One key never breaks the block it stands before.
    func testBackspaceUnderABreakKeepsABlockWhole() {
        for line in ["---", "| b |\n|---|", "![[b.png]]", "2. b", "> b", "```\nb\n```"] {
            let text = "a\n\n\(line)" as NSString
            XCTAssertNil(BlockGaps.change(NSRange(location: 2, length: 1), typing: "", selection: NSRange(location: 3, length: 0), in: text), line)
        }
    }

    /// A newline selected and deleted is only that newline.
    func testASelectedNewlineIsNoBackspace() {
        for (text, at) in [("a\n\nb", 1), ("a\n\nb", 2)] {
            let range = NSRange(location: at, length: 1)
            XCTAssertNil(BlockGaps.change(range, typing: "", selection: range, in: text as NSString))
        }
    }

    /// Spaces left at a line's end are no words for Return.
    func testReturnBeforeTrailingSpaces() {
        for (before, after) in [("a| \nb", "a\n\n| \nb"), ("a|  \n\nb", "a\n  \n|\nb")] {
            var page = GapPage(before)
            page.ret()
            XCTAssertEqual(page.marked, after)
        }
    }

    /// Words typed right under a list or a quote are a paragraph of their own:
    /// Markdown would read them as the last item going on.
    func testWordsUnderAListAreTheirOwn() {
        for (before, after) in [
            ("- a\n|", "- a\n\nx|"), ("1. a\n|", "1. a\n\nx|"), ("- a\nmore\n|", "- a\nmore\n\nx|"), ("> a\n|", "> a\n\nx|"),
            ("- a\n|\n- b", "- a\n\nx|\n- b"), ("- a\n|\n\n- b", "- a\n\nx|\n\n\n- b"),
            ("a\n|", "a\nx|"), ("## a\n|", "## a\nx|"), ("- a\n\n|", "- a\n\nx|"), ("- a\n  |", "- a\n  x|"), ("```\n- a\n|\n```", "```\n- a\nx|\n```"),
        ] {
            var page = GapPage(before)
            page.type("x")
            XCTAssertEqual(page.marked, after)
            page.backspace()
            page.type("x")
            XCTAssertEqual(page.marked, after, "deleted and typed again")
        }
    }

    /// The next item typed by hand goes on with the list, no blank line in it.
    func testAnItemTypedUnderAListJoinsIt() {
        for (before, marker, after) in [
            ("- a\n|", "-", "- a\n- |"), ("1. a\n|", "2.", "1. a\n2. |"), ("- a\n\n|", "-", "- a\n- |"), ("- a\n|", "[]", "- a\n- [ ] |"),
            ("a\n\n|", "-", "a\n\n- |"), ("- a\n\n\n|", "-", "- a\n\n\n- |"), ("- a\n|", "so", "- a\n\nso |"),
        ] {
            var page = GapPage(before)
            for letter in marker { page.type(String(letter)) }
            page.type(" ")
            XCTAssertEqual(page.marked, after)
        }
    }

    /// The slash menu and the format bar make an item of a line under a break.
    func testALineMadeAnItemUnderAListJoinsIt() {
        for (before, old, marker, after, number) in [
            ("1. a\n\n", 0, "2. ", "1. a\n2. ", 2), ("- a\n\nword", 0, "- ", "- a\n- word", 1), ("- a\n\n## word", 3, "- [ ] ", "- a\n- [ ] word", 1),
            ("1. a\n\nword", 0, "## ", "1. a\n\n## word", 2), ("1. a\n\n\nword", 0, "1. ", "1. a\n\n\n1. word", 1), ("1. a\n\n   b\n\nword", 0, "2. ", "1. a\n\n   b\n\n2. word", 2), ("words\n\n", 0, "- ", "words\n\n- ", 1), ("", 0, "- ", "- ", 1),
        ] {
            let text = before as NSString, line = text.lineRange(for: NSRange(location: text.length, length: 0))
            let edit = BlockGaps.marking(NSRange(location: line.location, length: old), with: marker, in: text)
            XCTAssertEqual(text.replacingCharacters(in: edit.range, with: edit.text), after)
            XCTAssertEqual(edit.caret, (after as NSString).range(of: marker, options: .backwards).upperBound)
            XCTAssertEqual(BlockGaps.nextNumber(on: line, in: text), number, before.debugDescription)
        }
    }

    /// Words typed right under a table are no row of it; a `|` starts its next one.
    func testWordsUnderATableAreTheirOwn() {
        let table = "| a | b |\n| - | - |\n| c | d |\n"
        for (under, typed, after) in [("|", "x", "\nx|"), ("|\n- b", "x", "\nx|\n- b"), ("\n|", "x", "\nx|"), ("|", "| e", "| e|"), ("|", "- e", "- e|")] {
            var page = GapPage(under)
            page.text = (table + (page.text as String)) as NSString
            page.caret += (table as NSString).length
            page.type(typed)
            XCTAssertEqual(page.marked, table + after)
        }
    }

    /// Whole lines pasted under a list or a quote are their own too; the
    /// newline they end with keeps them apart from what is below.
    func testLinesPastedUnderAListAreTheirOwn() {
        for (before, after) in [("- a\n|", "- a\n\nx\ny\n|"), ("> a\n|\nb", "> a\n\nx\ny\n|\nb"), ("a\n\n|\nb", "a\n\nx\ny\n|\nb"), ("- a\n\n|", "- a\n\nx\ny\n|")] {
            var page = GapPage(before)
            page.type("x\ny\n")
            XCTAssertEqual(page.marked, after)
        }
    }

    /// A divider typed right under words makes no heading of them. The
    /// properties being typed, and code, keep their lines.
    func testADividerUnderWordsIsNoHeading() {
        for (before, after) in [
            ("a\n--|", "a\n\n---|"), ("- a\nb\n--|\nc", "- a\nb\n\n---|\nc"), ("![a](b.png)\n--|", "![a](b.png)\n\n---|"), ("a\n  --|", "a\n\n  ---|"),
            ("a\n\n--|", "a\n\n---|"), ("# a\n--|", "# a\n---|"), ("- a\n--|", "- a\n---|"), ("--|", "---|"), ("a\n--|b", "a\n---|b"), ("a\n---|", "a\n----|"),
            ("---\ntitle: a\n--|", "---\ntitle: a\n---|"), ("---\ntitle: a\n--|\n# a", "---\ntitle: a\n---|\n# a"), ("```\na\n--|\n```", "```\na\n---|\n```"),
        ] {
            var page = GapPage(before)
            let row = page.row
            page.type("-")
            XCTAssertEqual(page.marked, after)
            XCTAssertEqual(page.row, row, "the divider stands where it was typed")
        }
    }

    /// The format bar and the shortcuts on an empty line: what is under it
    /// stays apart and still, and the same button again gives the line back.
    func testAMarkerOnAnEmptyLineLeavesTheLinesUnderIt() {
        for (before, marker, after) in [
            ("a\n\n|\nwords", "- ", "a\n\n- |\n\nwords"), ("a\n\n|\nwords", "- [ ] ", "a\n\n- [ ] |\n\nwords"), ("a\n\n|\nwords", "> ", "a\n\n> |\n\nwords"),
            ("a\n\n|\nwords", "## ", "a\n\n## |\nwords"), ("a\n\n|\n\nwords", "- ", "a\n\n- |\n\n\nwords"), ("a\n\n|\n- b", "- ", "a\n\n- |\n- b"),
            ("- a\n\n|\nwords", "- ", "- a\n- |\n\nwords"), ("a\n\n|", "- ", "a\n\n- |"),
        ] {
            let page = GapPage(before)
            var made = page
            made.write(BlockGaps.retyping(NSRange(location: page.caret, length: 0), with: marker, caret: page.caret, in: page.text))
            XCTAssertEqual(made.marked, after)
            guard !before.hasPrefix("-") else { continue }
            XCTAssertEqual([made.row, made.rows], [page.row, page.rows], after.debugDescription)
            let length = (marker as NSString).length
            made.write(BlockGaps.retyping(NSRange(location: made.caret - length, length: length), with: "", caret: made.caret, in: made.text))
            XCTAssertEqual(made.marked, before, "off again")
        }
        var words = GapPage("a\n\nwo|rds\nmore")
        words.write(BlockGaps.retyping(NSRange(location: 3, length: 0), with: "- ", caret: words.caret, in: words.text))
        XCTAssertEqual(words.marked, "a\n\n- wo|rds\nmore")
        words.write(BlockGaps.retyping(NSRange(location: 3, length: 2), with: "", caret: words.caret, in: words.text))
        XCTAssertEqual(words.marked, "a\n\nwo|rds\nmore")
    }

    /// Mid-line keys and forward Delete are the text view's own.
    func testOrdinaryTypingIsLeftAlone() {
        let text = "words\n\nmore words\n\nend" as NSString
        XCTAssertNil(BlockGaps.change(NSRange(location: 3, length: 0), typing: "x", selection: NSRange(location: 3, length: 0), in: text))
        XCTAssertNil(BlockGaps.change(NSRange(location: 3, length: 1), typing: "", selection: NSRange(location: 4, length: 0), in: text))
        XCTAssertNil(BlockGaps.change(NSRange(location: 5, length: 1), typing: "", selection: NSRange(location: 5, length: 0), in: text))
        XCTAssertNil(BlockGaps.change(NSRange(location: 6, length: 0), typing: " ", selection: NSRange(location: 6, length: 0), in: text), "a space leaves the line empty")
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
