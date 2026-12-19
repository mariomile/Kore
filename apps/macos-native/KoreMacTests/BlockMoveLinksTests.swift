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
        let moved = BlockMoveLinks.moved(["abcd"], from: "Projects/A.md", to: "Later/B.md", in: Vault(root: root))
        XCTAssertEqual(moved.targetName, "B")
        XCTAssertTrue(moved.bareNamesMeanSource)
        XCTAssertEqual(moved.rewrite("[[A#^abcd]]\n"), "[[B#^abcd]]\n")
    }
}
