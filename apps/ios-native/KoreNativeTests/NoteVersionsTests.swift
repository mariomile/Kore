import XCTest
@testable import Kore_Native

/// What an older version of a note keeps of the note as it is now.
final class NoteVersionsTests: XCTestCase {
    func testAPrivateNoteStaysPrivate() {
        let back = NoteVersions.restored("---\ntags: [sea]\n---\nOld tides\n", over: "---\ntags: [sea]\nprivate: true\n---\nTides\n")
        XCTAssertTrue(NoteText.isPrivate(back), back)
        XCTAssertTrue(back.contains("tags: [sea]") && back.hasSuffix("Old tides\n"), back)
        XCTAssertTrue(NoteText.isPrivate(NoteVersions.restored("Old tides\n", over: "---\nprivate: true\n---\nTides\n")), "a version with no properties")
        let secret = "---\nprivate: true\n---\nOld tides\n"
        XCTAssertEqual(NoteVersions.restored(secret, over: "Tides\n"), secret, "one that was private is private again")
        XCTAssertEqual(NoteVersions.restored("Old tides\n", over: "Tides\n"), "Old tides\n")
    }

    func testTheLinkIsTheOneTheNoteHas() {
        let link = NoteGist.Record(id: "a1", url: "https://gist.github.com/a1", file: "Tides.md", hash: "x")
        let old = NoteGist.Record(id: "b2", url: "https://gist.github.com/b2", file: "Tides.md", hash: "y")
        XCTAssertEqual(NoteVersions.restored("Old tides", over: NoteGist.setting(link, in: "Tides")), NoteGist.setting(link, in: "Old tides"))
        XCTAssertEqual(NoteVersions.restored(NoteGist.setting(old, in: "Old tides"), over: "Tides"), "Old tides", "a link deleted since doesn't come back")
    }
}
