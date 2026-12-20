import XCTest
@testable import Kore_Native

/// Links to a block follow it to the note it moved to, and no other link does.
final class BlockMoveLinksTests: XCTestCase {
    private func links(bare: Bool = true) -> BlockMoveLinks {
        BlockMoveLinks(source: "Projects/Plan.md", targetName: "Archive", ids: ["abcd"], bareNamesMeanSource: bare)
    }

    func testEveryWayOfNamingTheBlockFollows() {
        XCTAssertEqual(links().rewrite("[[Plan#^abcd]] ![[plan#^ABCD|it]] [[Projects/Plan#^abcd]] [[Projects/Plan.md#^abcd]]\r\n"),
                       "[[Archive#^abcd]] ![[Archive#^ABCD|it]] [[Archive#^abcd]] [[Archive#^abcd]]\r\n")
    }

    func testOtherLinksStay() {
        let text = "[[Plan#^abcd2]] [[Plan]] [[Plan#Heading]] [[Other#^abcd]] [[Old/Plan#^abcd]] Plan#^abcd"
        XCTAssertEqual(links().rewrite(text), text)
    }

    func testABareNameThatMeansAnotherNoteStays() {
        XCTAssertEqual(links(bare: false).rewrite("[[Plan#^abcd]] [[Projects/Plan#^abcd]]"), "[[Plan#^abcd]] [[Archive#^abcd]]")
    }

    // MARK: Same-note links (move-branch.ts leaveFrom / landIn)

    /// Applies `leaving`'s edits, as the editor does.
    private func left(_ text: String) -> String {
        let ns = NSMutableString(string: text)
        for edit in links().leaving(text) { ns.replaceCharacters(in: edit.range, with: edit.name) }
        return ns as String
    }

    func testTheSourcesOwnLinksToAMovedLineNameTheTarget() {
        XCTAssertEqual(left("See [[#^abcd]] and ![[#^abcd|quote]], [[Plan#^abcd]], [[#^keep]]\n"),
                       "See [[Archive#^abcd]] and ![[Archive#^abcd|quote]], [[Archive#^abcd]], [[#^keep]]\n")
    }

    func testTheSourceKeepsLinksInCodeAndOtherIds() {
        let text = "```\n[[#^abcd]]\n```\n[[#^abcd2]] [[Other#^abcd]] `[[#^abcd]]` ``a ` [[#^abcd]]``\r\n"
        XCTAssertEqual(left(text), text)
        XCTAssertEqual(left("a ` tick [[#^abcd]] `code` [[#^abcd]]"), "a ` tick [[#^abcd]] `code` [[Archive#^abcd]]", "paired as Markdown pairs them")
    }

    func testTheTargetsLinksToTheBlockBecomeItsOwn() {
        XCTAssertEqual(links().receiving("[[Plan#^abcd|it]] [[#^abcd]] [[Plan#^keep]] `[[Plan#^abcd]]`\n"),
                       "[[#^abcd|it]] [[#^abcd]] [[Plan#^keep]] `[[Plan#^abcd]]`\n")
    }

    func testTheMovedTextNamesTheSourceForLinesThatStayed() {
        XCTAssertEqual(links().landing("- moved ^abcd\n  - see [[#^keep]], [[#^abcd]], [[Plan#^abcd|me]]\n"),
                       "- moved ^abcd\n  - see [[Plan#^keep]], [[#^abcd]], [[#^abcd|me]]\n")
        XCTAssertEqual(links(bare: false).landing("[[#^keep]]\n"), "[[Projects/Plan#^keep]]\n")
    }

    func testAnotherNotesSameNoteLinksAreItsOwn() {
        XCTAssertEqual(links().rewrite("[[#^abcd]] [[Plan#^abcd]]\n"), "[[#^abcd]] [[Archive#^abcd]]\n")
    }
}
