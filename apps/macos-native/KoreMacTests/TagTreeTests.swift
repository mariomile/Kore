import XCTest
@testable import Kore_Native

/// The sidebar's Tags shelf nests sub-tags as Tauri's (tag-tree.ts).
final class TagTreeTests: XCTestCase {
    private func row(_ tag: String, _ count: Int, direct: Bool = true) -> TagNode.Row {
        TagNode.Row(key: tag.lowercased(), tag: tag, count: count, direct: direct)
    }

    func testSubTagsNestUnderTheirParent() {
        let tree = TagNode.tree([row("domain/product/framework", 2), row("domain", 5, direct: false), row("domain/product", 4), row("ideas", 1)])
        XCTAssertEqual(tree.map(\.key), ["domain", "ideas"])
        XCTAssertEqual(tree[0].children.map(\.name), ["product"])
        XCTAssertEqual(tree[0].children[0].children.map(\.name), ["framework"])
        XCTAssertEqual(tree[0].count, 5, "a parent counts its whole subtree")
    }

    func testAMissingParentHangsFromTheNearestAncestor() {
        let tree = TagNode.tree([row("a", 3), row("a/b/c", 1)])
        XCTAssertEqual(tree.first?.children.map(\.key), ["a/b/c"])
    }

    func testATypesSubTagsComeUpByTheirFullPath() {
        let tree = TagNode.tree([row("book", 3), row("book/sci-fi", 2), row("work", 1)])
        let shelf = TagNode.shelf(tree, types: ["book"])
        XCTAssertEqual(shelf.map(\.name), ["book/sci-fi", "work"])
    }

    func testAWrapperLeftEmptyDrops() {
        let tree = TagNode.tree([row("type", 4, direct: false), row("type/person", 4)])
        XCTAssertTrue(TagNode.shelf(tree, types: ["type/person"]).isEmpty)
    }

    func testTheFilterKeepsMatchesAndOpensTheirParents() {
        let tree = TagNode.tree([row("domain", 5), row("domain/product", 4), row("ideas", 1)])
        let found = TagNode.filter(tree, "prod")
        XCTAssertEqual(found?.nodes.map(\.key), ["domain"])
        XCTAssertEqual(found?.expand, ["domain"])
        XCTAssertNil(TagNode.filter(tree, "zzz"))
    }
}
