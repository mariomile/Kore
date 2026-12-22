import XCTest
@testable import Kore_Native

/// Links that follow blocks moved to another note (move-branch.ts).
final class BlockMoveLinksTests: XCTestCase {
    private func links(_ ids: [String], bare: Bool = true) -> BlockMoveLinks {
        BlockMoveLinks(source: "Projects/A.md", targetName: "B", ids: ids, bareNamesMeanSource: bare)
    }

    func testOnlyTheMovedIdIsFollowedWhole() {
        XCTAssertEqual(links(["abcd"]).rewrite("x [[A#^abcd]] y [[A#^abcd2]]\n"), "x [[B#^abcd]] y [[A#^abcd2]]\n")
    }

    func testAliasEmbedCaseAndLineEndingsStay() {
        let text = "[[A#^abcd|the text]]\r\n![[a#^ABCD]] [[A#^abcd ]]\r\n"
        XCTAssertEqual(links(["abcd"]).rewrite(text), "[[B#^abcd|the text]]\r\n![[B#^ABCD]] [[B#^abcd ]]\r\n")
    }

    func testHeadingsAndOtherNotesAreLeftAlone() {
        let text = "[[A#Head]] [[Other/A#^abcd]] [[C#^abcd]]\n"
        XCTAssertEqual(links(["abcd"]).rewrite(text), text)
    }

    func testPathQualifiedLinksAreFollowed() {
        XCTAssertEqual(links(["abcd"]).rewrite("[[Projects/A#^abcd]] [[projects/a.md#^abcd]]\n"), "[[B#^abcd]] [[B#^abcd]]\n")
    }

    func testABareNameThatMeansAnotherNoteIsNotFollowed() {
        XCTAssertEqual(links(["abcd"], bare: false).rewrite("[[A#^abcd]] ![[Projects/A#^ABCD]]\n"), "[[A#^abcd]] ![[B#^ABCD]]\n")
    }

    func testWithoutAnIndexBothNamesAreBare() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("blockmove-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let moved = BlockMoveLinks.moved(["abcd"], from: "Projects/A.md", to: "Later/B.md", in: vault)
        // A vault now opens its index even when empty (iPhone 0.3.38): a
        // target it cannot find yet is named by its path, which always resolves.
        let target = vault.index == nil ? "B" : "Later/B"
        XCTAssertEqual(moved.targetName, target)
        XCTAssertTrue(moved.bareNamesMeanSource)
        XCTAssertEqual(moved.rewrite("[[A#^abcd]]\n"), "[[\(target)#^abcd]]\n")
    }

    // MARK: Same-note links (move-branch.ts leaveFrom / landIn)

    /// Applies `leaving`'s edits, as the editor does.
    private func left(_ links: BlockMoveLinks, _ text: String) -> String {
        let ns = NSMutableString(string: text)
        for edit in links.leaving(text) { ns.replaceCharacters(in: edit.range, with: edit.name) }
        return ns as String
    }

    func testTheSourcesOwnLinksToAMovedLineNameTheTarget() {
        let text = "See [[#^abcd]] and ![[#^abcd|quote]], [[A#^abcd]], [[#^keep]]\n"
        XCTAssertEqual(left(links(["abcd"]), text), "See [[B#^abcd]] and ![[B#^abcd|quote]], [[B#^abcd]], [[#^keep]]\n")
    }

    func testTheSourceKeepsLinksInCodeAndOtherIds() {
        let text = "```\n[[#^abcd]]\n```\n[[#^abcd2]] [[C#^abcd]]\r\n"
        XCTAssertEqual(left(links(["abcd"]), text), text)
    }

    func testTheMovedTextNamesTheSourceForLinesThatStayed() {
        let moved = "- moved ^abcd\n  - see [[#^keep]], [[#^abcd]], [[A#^abcd|me]]\n"
        XCTAssertEqual(links(["abcd"]).landing(moved), "- moved ^abcd\n  - see [[A#^keep]], [[#^abcd]], [[#^abcd|me]]\n")
    }

    func testTheMovedTextNamesASourceThatSharesItsNameByPath() {
        XCTAssertEqual(links(["abcd"], bare: false).landing("[[#^keep]]\n"), "[[Projects/A#^keep]]\n")
    }

    func testAnotherNotesSameNoteLinksAreItsOwn() {
        XCTAssertEqual(links(["abcd"]).rewrite("[[#^abcd]] [[A#^abcd]]\n"), "[[#^abcd]] [[B#^abcd]]\n")
    }
}
