import XCTest
@testable import Kore_Native

/// The Tags list under the types: a vault's files give the tree Kore on the
/// Mac shows (the tree's own rules are in KoreMacTests/TagTreeTests).
final class TagTreeTests: XCTestCase {
    /// `name count`, children in brackets.
    private func drawn(_ tags: [TagNode]) -> String {
        tags.map { "\($0.name) \($0.count)" + ($0.children.isEmpty ? "" : " [\(drawn($0.children))]") }.joined(separator: ", ")
    }

    func testAVaultsTagsNestAndCountEachNoteOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, tags) in [("one", "Domain/AI, domain/design"), ("two", "domain/ai/agents"), ("three", "person"), ("four", "book, book/sci-fi")] {
            let url = root.appendingPathComponent("notes/\(name).md")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "---\ntags: [\(tags)]\n---\n# \(name)\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let tree = Vault(root: root).tagTree()
        XCTAssertEqual(drawn(TagNode.shelf(tree, types: ["person", "book"])), "book/sci-fi 1, Domain 2 [AI 2 [agents 1], design 1]")
    }
}
