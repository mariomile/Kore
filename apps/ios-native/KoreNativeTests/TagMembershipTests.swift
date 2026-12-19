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

    /// The page hides a tag-only line, so the header must show its tags.
    @MainActor func testTheNotesHeaderShowsEveryTagItIsAMemberOf() {
        let model = NoteChromeModel()
        model.head = "---\ntags: company, Client\n---\n"
        model.lineTags = TagMembership.lineTagNames("# Dusk Bot\n#Voice #client\n\nWords with #mention.\n")
        XCTAssertEqual(model.tags, ["company", "Client", "Voice"])
    }

    func testRemovingATagFromATextOfTags() {
        XCTAssertEqual(NoteText.removingTag("---\ntags: company, client\n---\nBody\n", tag: "client"), "---\ntags:\n  - company\n---\nBody\n")
        // Core's removeBodyTag cases (body-tag.test.ts).
        for (body, tag, left) in [
            ("# Dusk\n#voice #ai\n\nBody\n", "voice", "# Dusk\n#ai\n\nBody\n"),
            ("Some prose.\n\n#book\n", "book", "Some prose.\n"),
            ("#book\n\nSee also #Book later.\n", "book", "See also later.\n"),
            ("Para one.\n#book\nPara two.\n", "book", "Para one.\n\nPara two.\n"),
            ("real #book\n\n```\n#book\n```\n", "book", "real\n\n```\n#book\n```\n"),
            ("use `see #book` here\n\n#book\n", "book", "use `see #book` here\n"),
            ("See [[Page #book]].\n\n#book\n", "book", "See [[Page #book]].\n"),
        ] { XCTAssertEqual(NoteText.removingTag(body, tag: tag), left) }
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
        let person = vault.tags().first { $0.tag == "person" }
        XCTAssertEqual(person?.count, 2)
        // The Types list reads the same members.
        let typed = vault.memberTags()
        XCTAssertEqual(typed.filter { $0.value.contains("person") }.count, 2)
    }
}
