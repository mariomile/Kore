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
        let t = text as NSString
        let edit = BlockOps.turned(block(needle, in: t), into: prefix, keepIndent: keepIndent, in: t)
        return t.replacingCharacters(in: edit.range, with: edit.replacement)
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
        XCTAssertEqual(callout("Plan", in: "\t- Plan\n\t\t- one\n"), "> [!NOTE]\n> Plan\n> - one\n")
    }

    /// A line that Markdown would read as more of the callout stays out of it.
    func testTheLinesAroundStayOutside() {
        XCTAssertEqual(callout("One", in: "One\nTwo\n"), "> [!NOTE]\n> One\n\nTwo\n")
        XCTAssertEqual(callout("One", in: "1. One\n2. Two\n"), "> [!NOTE]\n> One\n\n2. Two\n")
        XCTAssertEqual(callout("Mine", in: "> quoted\nMine\n> quoted too\n"), "> quoted\n\n> [!NOTE]\n> Mine\n\n> quoted too\n")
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

    /// A link to a callout names its last line: an id on its head would be its title.
    func testALinkToACalloutKeepsItsHead() throws {
        let text = "> [!NOTE]\n> one\n" as NSString
        let link = try XCTUnwrap(BlockOps.linkToLine(text.lineRange(for: NSRange(location: 0, length: 0)), note: "N", in: text))
        XCTAssertEqual(link.append?.at, 15)
    }
}
