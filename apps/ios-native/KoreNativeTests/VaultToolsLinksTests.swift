import XCTest
@testable import Kore_Native

/// The chat's models get the notes to follow with each note they read, and
/// all the notes around one when they ask.
final class VaultToolsLinksTests: XCTestCase {
    private var vault: TestVault!

    override func setUpWithError() throws {
        vault = try TestVault()
        try vault.write("Atlas.md", "---\nowner: \"[[Ada]]\"\n---\nSee [[Colors]] and [[Diary]].\n")
        try vault.write("Ada.md", "Ada\n")
        try vault.write("Colors.md", "Colors\n")
        try vault.write("Diary.md", "---\nprivate: true\n---\nSecret\n")
    }

    override func tearDown() { vault.remove() }

    func testReadingANoteBringsTheNotesToFollow() throws {
        let read = try VaultTools(vault: vault.vault, allowPrivate: false).run("read_notes", input: ["paths": ["Atlas"]]).text
        let follow = try XCTUnwrap(read.components(separatedBy: "Notes to follow:\n").last)
        XCTAssertTrue(follow.hasPrefix("- Ada.md: "), follow)
        XCTAssertTrue(follow.contains("- Colors.md: "), follow)
        XCTAssertFalse(follow.contains("Diary"), follow)
        XCTAssertTrue(try VaultTools(vault: vault.vault, allowPrivate: true).run("read_notes", input: ["paths": ["Atlas"]]).text.contains("- Diary.md: "))
    }

    func testTheNotesAroundANote() throws {
        let tools = VaultTools(vault: vault.vault, allowPrivate: false)
        let around = try tools.run("note_neighborhood", input: ["path": "Atlas"])
        XCTAssertEqual(around.activity.paths, ["Ada.md", "Colors.md"])
        XCTAssertEqual(try tools.run("note_neighborhood", input: ["path": "Atlas", "relation": "Owner"]).activity.paths, ["Ada.md"])
        XCTAssertEqual(try tools.run("note_neighborhood", input: ["path": "Atlas", "limit": 1]).activity.paths.count, 1)
        XCTAssertThrowsError(try tools.run("note_neighborhood", input: ["path": "Diary"]))
    }
}
