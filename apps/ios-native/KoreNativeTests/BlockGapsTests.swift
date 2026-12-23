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
            ("- a\n|", "-", "- a\n- |"), ("1. a\n|", "2.", "1. a\n2. |"), ("- a\n\n|", "-", "- a\n- |"), ("- a\n|", "[]", "- a\n[] |"),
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
            ("1. a\n\nword", 0, "## ", "1. a\n\n## word", 2), ("1. a\n\n\nword", 0, "1. ", "1. a\n\n\n1. word", 1), ("words\n\n", 0, "- ", "words\n\n- ", 1), ("", 0, "- ", "- ", 1),
        ] {
            let text = before as NSString, line = text.lineRange(for: NSRange(location: text.length, length: 0))
            let edit = BlockGaps.marking(NSRange(location: line.location, length: old), with: marker, in: text)
            XCTAssertEqual(text.replacingCharacters(in: edit.range, with: edit.text), after)
            XCTAssertEqual(edit.caret, (after as NSString).range(of: marker, options: .backwards).upperBound)
            XCTAssertEqual(BlockGaps.nextNumber(on: line, in: text), number, before.debugDescription)
        }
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
