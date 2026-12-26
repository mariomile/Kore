import XCTest
@testable import Kore_Native

/// Turn into: Callout, and back (Mario 2026-12-22): the one rule iPhone and
/// Mac share for a block that becomes an Obsidian callout.
final class CalloutBlockTests: XCTestCase {
    private func block(_ needle: String, in text: NSString) -> NSRange {
        BlockModel.block(at: text.lineRange(for: NSRange(location: text.range(of: needle).location, length: 0)), in: text)
    }

    /// The note once the blocks holding `needles` are turned into callouts.
    private func callout(_ needles: String..., in text: String) -> String {
        let out = NSMutableString(string: text)
        for edit in BlockOps.callouts(from: needles.map { block($0, in: text as NSString) }, in: text as NSString).reversed() {
            out.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return out as String
    }

    private func turn(_ needle: String, into prefix: String, keepIndent: Bool = true, in text: String) -> String {
        let source = text as NSString
        let edit = BlockOps.turned(block(needle, in: source), into: prefix, keepIndent: keepIndent, in: source)
        return source.replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testABlockBecomesACalloutHoldingItsWords() {
        XCTAssertEqual(callout("Words", in: "Words"), "> [!NOTE]\n> Words")
        XCTAssertEqual(callout("Words", in: "Up\n\nWords\n\nDown\n"), "Up\n\n> [!NOTE]\n> Words\n\nDown\n")
        XCTAssertEqual(callout("Title", in: "## Title\n\nBody\n"), "> [!NOTE]\n> Title\n\nBody\n")
        XCTAssertEqual(callout("Call", in: "- [ ] Call Anna\n"), "> [!NOTE]\n> Call Anna\n")
    }

    /// The lines under an item come along, still a list.
    func testAnItemTakesItsChildrenIn() {
        XCTAssertEqual(callout("Plan", in: "- Plan\n  - one\n    - deep\n\n  - two\n- Next\n"),
                       "> [!NOTE]\n> Plan\n> - one\n>   - deep\n>\n> - two\n- Next\n")
        XCTAssertEqual(callout("Plan", in: "- Plan\n  - one\n\t- deep\n"), "> [!NOTE]\n> Plan\n> - one\n>   - deep\n", "a tab in a two-space list")
    }

    /// At the margin it would end the list, and leave the items after it without one.
    func testANestedItemStaysInItsList() {
        let list = "- Plan\n\t- one\n\t- two\n", made = "- Plan\n\t> [!NOTE]\n\t> one\n\t- two\n"
        XCTAssertEqual(callout("one", in: list), made)
        XCTAssertEqual(turn("one", into: "- ", in: made), list)
    }

    /// A line that Markdown would read as more of the callout stays out of it.
    func testTheLinesAroundStayOutside() {
        XCTAssertEqual(callout("One", in: "One\nTwo\n"), "> [!NOTE]\n> One\n\nTwo\n")
        XCTAssertEqual(callout("One", in: "1. One\n2. Two\n"), "> [!NOTE]\n> One\n\n2. Two\n")
        XCTAssertEqual(callout("Mine", in: "> quoted\nMine\n> quoted too\n"), "> quoted\n\n> [!NOTE]\n> Mine\n\n> quoted too\n")
        XCTAssertEqual(callout("Mine", in: "- item\n  > quoted\nMine\n"), "- item\n  > quoted\n\n> [!NOTE]\n> Mine\n")
    }

    /// Blocks next to each other share one callout, each as it was.
    func testNeighboursShareOneCallout() {
        XCTAssertEqual(callout("one", "two", in: "- one\n- two\n- three\n"), "> [!NOTE]\n> - one\n> - two\n- three\n")
        XCTAssertEqual(callout("Head", "Body", in: "## Head\n\nBody\n"), "> [!NOTE]\n> ## Head\n>\n> Body\n")
        XCTAssertEqual(callout("A", "C", in: "A\n\nB\n\nC\n"), "> [!NOTE]\n> A\n\nB\n\n> [!NOTE]\n> C\n")
    }

    /// Every line of the quote goes in, whichever was picked.
    func testAQuoteBecomesACalloutWhole() {
        XCTAssertEqual(callout("two", in: "> one\n> two\n"), "> [!NOTE]\n> one\n> two\n")
        XCTAssertEqual(callout("one", "two", in: "> one\n> two\n"), "> [!NOTE]\n> one\n> two\n")
    }

    /// A callout already, a page (its lines are its content), a table and code stay.
    func testWhatStaysAsItIs() {
        for text in ["> [!tip] Hey\n> a line\n", "- Page ^page-abc123\n  - inside\n", "| a |\n| --- |\n| b |\n", "```\na\n```\n"] {
            XCTAssertEqual(callout("a", in: text), text)
        }
    }

    /// A callout is one block, from any of its lines, and moves as one.
    func testACalloutIsOneBlock() {
        let text = "Up\n\n> [!NOTE]\n> one\n> two\n\nDown\n" as NSString
        for needle in ["[!NOTE]", "one", "two"] {
            XCTAssertEqual(text.substring(with: BlockModel.whole(at: text.lineRange(for: text.range(of: needle)), in: text) ?? NSRange()), "> [!NOTE]\n> one\n> two\n")
        }
        let move = BlockOps.move(at: text.range(of: "one").location, up: true, in: text)
        XCTAssertEqual(move.map { text.replacingCharacters(in: $0.range, with: $0.replacement) }, "> [!NOTE]\n> one\n> two\n\nUp\n\nDown\n")
        let copy = BlockOps.duplicate(block("one", in: text), in: text)
        XCTAssertEqual(copy.text, "\n> [!NOTE]\n> one\n> two\n", "two callouts that touch would read as one")
    }

    func testACalloutTurnsBack() {
        let text = "> [!NOTE]\n> Plan\n> - one\n>\n> - two\n\nDown\n"
        XCTAssertEqual(turn("Plan", into: "", in: text), "Plan\n- one\n\n- two\n\nDown\n")
        XCTAssertEqual(turn("Plan", into: "## ", keepIndent: false, in: text), "## Plan\n- one\n\n- two\n\nDown\n")
        XCTAssertEqual(turn("Plan", into: "> ", keepIndent: false, in: text), "> Plan\n> - one\n>\n> - two\n\nDown\n")
        XCTAssertEqual(turn("Hey", into: "", in: "> [!tip]- Hey\n> there\n"), "Hey\nthere\n", "its title is its first line")
        XCTAssertEqual(turn("plain", into: "- ", in: "  plain\n"), "  - plain\n", "any other block keeps the old rule")
    }

    /// In a list the words take the marker and what was under them goes back under.
    func testAnItemComesBackWithItsChildren() {
        XCTAssertEqual(turn("Plan", into: "- ", in: "> [!NOTE]\n> Plan\n> - one\n>   - deep\n"), "- Plan\n\t- one\n\t  - deep\n")
        XCTAssertEqual(turn("one", into: "- [ ] ", in: "> [!NOTE]\n> - one\n> - two\n"), "- [ ] one\n- two\n")
    }

    /// A marker would break what the callout opens with; an empty line takes none.
    func testWhatACalloutHoldsStaysWhole() {
        XCTAssertEqual(turn("code", into: "## ", in: "> [!NOTE]\n> ```\n> code\n> ```\n"), "```\ncode\n```\n")
        XCTAssertEqual(turn("tip", into: "", in: "> [!NOTE]\n> > [!tip] x\n> > y\n"), "> [!tip] x\n> y\n")
        XCTAssertEqual(turn("Body", into: "## ", in: "> [!NOTE]\n>\n> Body\n"), "## Body\n")
        let text = "> [!NOTE]\n> one\n" as NSString
        XCTAssertEqual(BlockOps.fenced(block("one", in: text), in: text).replacement, "```\none\n```\n")
    }

    private func applied(_ edits: [(range: NSRange, replacement: String)], to text: String) -> String {
        let out = NSMutableString(string: text)
        for edit in edits.reversed() { out.replaceCharacters(in: edit.range, with: edit.replacement) }
        return out as String
    }

    /// Turn into: Code block. Neighbours share one fence; cards and pages stay out.
    func testNeighboursShareOneCodeBlock() {
        func code(_ needles: String..., in text: String) -> String {
            applied(BlockOps.fenced(from: needles.map { block($0, in: text as NSString) }, in: text as NSString).map { ($0.range, $0.replacement) }, to: text)
        }
        XCTAssertEqual(code("one", "two", in: "- one\n- two\n- three\n"), "```\none\ntwo\n```\n- three\n")
        XCTAssertEqual(code("A", "C", in: "A\n\nB\n\nC"), "```\nA\n```\n\nB\n\n```\nC\n```")
        XCTAssertEqual(code("Up", "in", in: "Up\n\n> [!NOTE]\n> in\n"), "```\nUp\n```\n\n```\nin\n```\n")
        XCTAssertEqual(code("npm", in: "- ```npm i``` installs it\n"), "```\n- ```npm i``` installs it\n```\n", "no word may end the fence")
        for text in ["- Page a ^page-abc123\n  - inside\n", "| a |\n| --- |\n| b |\n", "```\na\n```\n",
                     "- a\n  ```mermaid\n  graph TD\n  ```\n", "> [!NOTE] a\n> | b |\n> | --- |\n> | c |\n", "> [!NOTE] a\n> ```\n> # code\n> ```\n"] {
            XCTAssertEqual(code("a", in: text), text, "what it holds would be lost")
        }
    }

    func testCodeOpensBackIntoItsLines() {
        func text(_ source: String) -> String {
            let note = source as NSString
            let fence = BlockModel.fences(in: note)[0]
            return applied([BlockOps.unfenced(fence, in: note)].map { ($0.range, $0.replacement) }, to: source)
        }
        XCTAssertEqual(text("Up\n```swift\nlet a = 1\n\n  b()\n```\nDown\n"), "Up\nlet a = 1\n\n  b()\nDown\n")
        XCTAssertEqual(text("```\na\n```"), "a")
        XCTAssertEqual(text("```\nstill open"), "still open")
        XCTAssertEqual(text("```\n```\nDown\n"), "\nDown\n")
    }

    /// Several blocks into a numbered list, or out of one: each list counts once.
    func testEveryListTouchedCounts() {
        func counted(_ needles: String..., in text: String) -> String {
            let made = applied(BlockOps.numbered(needles.map { block($0, in: text as NSString) }, in: text as NSString).map { ($0.range, $0.replacement) }, to: text) as NSString
            let starts = needles.map { block($0, in: made).location }
            return applied(BlockOps.renumbered(around: starts, in: made).map { ($0.range, $0.number) }, to: made as String)
        }
        XCTAssertEqual(counted("a", "b", "c", in: "a\nb\nc\n1. d\n"), "1. a\n2. b\n3. c\n4. d\n")
        XCTAssertEqual(counted("b", in: "1. a\nb\n"), "1. a\n2. b\n", "on from the list above")
        XCTAssertEqual(counted("A", "B", "C", in: "A\n\nB\n\nC\n"), "1. A\n\n2. B\n\n3. C\n")
        XCTAssertEqual(counted("A", "B", "C", in: "A\n```\nx\n```\nB\nC\n"), "1. A\n```\nx\n```\n1. B\n2. C\n")
        XCTAssertEqual(counted("A", "B", in: "A\n\nTop\n\nB\n"), "1. A\n\nTop\n\n1. B\n", "apart, each counts from 1")
        XCTAssertEqual(counted("Run", in: "- Run\n  ```\n  1. x\n  1. y\n  ```\n"), "1. Run\n  ```\n  1. x\n  1. y\n  ```\n", "code keeps its numbers")
        XCTAssertEqual(counted("x", in: "```\nx\n```\n"), "```\nx\n```\n")
        XCTAssertEqual(counted("A", in: "- A\n\n  text\n  - x\n"), "1. A\n\n   text\n   - x\n", "its text stays under its words")
        XCTAssertEqual(counted("A", "text", "B", in: "**1. A**\n\ntext\n\n**2. B**\n\nmore\n"), "1. **A**\n\n   text\n\n2. **B**\n\nmore\n", "numbers written in the words")
        XCTAssertEqual(counted("A", in: "- A\n  - 1) x\n"), "1. A\n  - 1) x\n", "what a block holds is not picked")
        XCTAssertEqual(counted("e", in: "5. e\n6. f\n"), "5. e\n6. f\n", "numbered already")
    }

    /// A block moved in a list with text between its items: the numbers go by place.
    func testAMoveCountsOverAnItemsText() throws {
        let text = "1. a\n\n   text\n\n2. b\n\n   more\n\n3. c\n" as NSString
        let move = try XCTUnwrap(BlockOps.move(at: text.range(of: "b").location, up: true, in: text))
        let moved = text.replacingCharacters(in: move.range, with: move.replacement) as NSString
        let numbers = BlockOps.renumbered(around: move.range.location, in: moved, start: move.firstNumber)
        XCTAssertEqual(applied(numbers.map { ($0.range, $0.number) }, to: moved as String), "1. b\n\n   more\n\n2. a\n\n   text\n\n3. c\n")
    }

    /// A link to a callout names its last line: an id on its head would be its title.
    func testALinkToACalloutKeepsItsHead() throws {
        let text = "> [!NOTE]\n> one\n" as NSString
        let link = try XCTUnwrap(BlockOps.linkToLine(text.lineRange(for: NSRange(location: 0, length: 0)), note: "N", in: text))
        XCTAssertEqual(link.append?.at, 15)
        for text in ["> [!NOTE] Only\n", "> [!NOTE]\n> ```\n> code\n> ```\n"] as [NSString] {
            XCTAssertNil(BlockOps.linkToLine(NSRange(location: 0, length: 0), note: "N", in: text), "an id there would break it")
        }
    }
}
