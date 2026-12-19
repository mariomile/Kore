import XCTest
@testable import Kore_Native

/// Nested tags answer as Kore's own: the cases of packages/core's
/// tag-tree.test.ts, then the same over a vault's files.
final class TagNodeTests: XCTestCase {
    private func tag(_ name: String, _ count: Int, used: Bool = false) -> TagNode {
        TagNode(key: name.lowercased(), tag: name, count: count, isUsed: used)
    }

    /// `name count`, children in brackets.
    private func drawn(_ tags: [TagNode]) -> String {
        tags.map { "\($0.name) \($0.count)" + ($0.children.isEmpty ? "" : " [\(drawn($0.children))]") }.joined(separator: ", ")
    }

    func testEachTagHangsUnderItsNearestAncestor() {
        let tree = TagNode.tree([tag("type/Person", 4), tag("Book", 2), tag("type", 5), tag("domain/ai", 1), tag("a/", 1)], types: [])
        XCTAssertEqual(tree.map(\.key), ["book", "domain/ai", "type"])
        XCTAssertEqual(drawn(tree), "Book 2, ai 1, type 5 [Person 4]")
    }

    func testTypesLeaveAndTheirSubTagsMoveUp() {
        let tags = [tag("type", 6), tag("type/Project", 4), tag("type/person", 2), tag("domain", 3), tag("domain/ai", 3),
                    tag("Area", 5), tag("Area/health", 1), tag("book", 2)]
        XCTAssertEqual(drawn(TagNode.tree(tags, types: ["type/project", "type/person", "area", "recipe"])), "Area/health 1, book 2, domain 3 [ai 3]")
        XCTAssertEqual(drawn(TagNode.tree(tags, types: [])), "Area 5 [health 1], book 2, domain 3 [ai 3], type 6 [person 2, Project 4]")
    }

    func testAParentNotesCarryStaysWhenItsChildrenAreTypes() {
        let children = [tag("type/person", 2, used: true)]
        XCTAssertEqual(drawn(TagNode.tree([tag("type", 3, used: true)] + children, types: ["type/person"])), "type 3")
        XCTAssertEqual(TagNode.tree([tag("type", 2)] + children, types: ["type/person"]), [])
    }

    func testAVaultsTagsNestAndCountEachNoteOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, tags) in [("one", "Domain/AI, domain/design"), ("two", "domain/ai/agents"), ("three", "person")] {
            let url = root.appendingPathComponent("notes/\(name).md")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "---\ntags: [\(tags)]\n---\n# \(name)\n".write(to: url, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(drawn(Vault(root: root).tagTree(types: ["person"])), "Domain 2 [AI 2 [agents 1], design 1]")
    }
}
