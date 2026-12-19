import XCTest
@testable import Kore_Native

/// filterFolderTree (folder-tree.ts) on the Mac sidebar's folder index.
final class FolderFilterTests: XCTestCase {
    private let tree: [String: [String]] = [
        "": ["Projects", "System", "daily"],
        "System": ["System/identity", "System/memory"],
        "System/memory": ["System/memory/decisions", "System/memory/episodes"],
        "Projects": ["Projects/Atlas"],
    ]

    func testAnEmptyQueryKeepsTheWholeTree() throws {
        let found = try XCTUnwrap(MacFolderTree.filter(tree, "  "))
        XCTAssertEqual(found.children, tree)
        XCTAssertTrue(found.expand.isEmpty)
    }

    func testAMatchKeepsOnlyItsBranchAndOpensItsParents() throws {
        let found = try XCTUnwrap(MacFolderTree.filter(tree, "EPISOD"))
        XCTAssertEqual(found.children[""], ["System"])
        XCTAssertEqual(found.children["System"], ["System/memory"])
        XCTAssertEqual(found.children["System/memory"], ["System/memory/episodes"])
        XCTAssertEqual(found.expand, ["System", "System/memory"])
    }

    func testAMatchingFolderStaysWhole() throws {
        let found = try XCTUnwrap(MacFolderTree.filter(tree, "memory"))
        XCTAssertEqual(found.children["System/memory"], ["System/memory/decisions", "System/memory/episodes"])
        XCTAssertEqual(found.expand, ["System"])
    }

    func testNoMatchIsNil() {
        XCTAssertNil(MacFolderTree.filter(tree, "zzz"))
    }
}
