import XCTest
@testable import Kore_Native

/// Kore's tag membership (extract.test.ts "tells membership ... from mentions")
/// and the counts built on it: the tag list and the Types list agree.
final class TagMembershipTests: XCTestCase {
    private func members(_ text: String) -> [String] { Vault.typedTags(text) }

    func testMembershipFromFrontmatterAndTagOnlyLines() {
        XCTAssertEqual(members("---\ntags: [book]\n---\n# Dune\n\nI loved this #scifi novel."), ["book"])
        XCTAssertEqual(members("# Dune\n#book #Novel\n\nBody."), ["book", "novel"])
        XCTAssertEqual(members("# Dune\n\nBody with #mention.\n\n#book\n"), ["book"])
        XCTAssertEqual(members("# Day\n\nThe #book was good.\n\nMore notes."), [])
        XCTAssertEqual(members("# Sarah\n\n- Type: #person\n- Met at the conference"), [])
    }

    func testTagListCountsMembersOnlyAndSkipsDailyNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("People/Ada.md", "---\ntags: [person]\n---\n# Ada\n")
        try write("People/Grace.md", "# Grace\n#person\n\nAdmiral.")
        try write("notes/sarah.md", "# Sarah\n\n- Type: #person\n")
        try write("daily/2026-12-11.md", "Met #person Ada.\n\n#person\n")
        let vault = Vault(root: root)
        let person = vault.tags()?.first { $0.tag == "person" }
        XCTAssertEqual(person?.count, 2)
        // The Types list reads the same members.
        let typed = vault.frontmatterTags(of: ["People/Ada.md", "People/Grace.md", "notes/sarah.md"])
        XCTAssertEqual(typed.filter { $0.value.contains("person") }.count, 2)
    }
}
