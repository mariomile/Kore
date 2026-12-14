import XCTest
@testable import Kore_Native

/// The editor's save against another writer: separate lines merge, the same
/// lines changed two ways keep this side and hand theirs back, and nothing
/// ever writes a conflict copy (Kore #568).
final class NoteSaveTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("note-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String) throws {
        try text.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    }

    func testClashesOnlyWhenTheSameLinesChangeTwoWays() {
        let base = "one\ntwo\nthree\n"
        XCTAssertFalse(NoteMerge.clashes(base: base, ours: "one!\ntwo\nthree\n", theirs: "one\ntwo\nthree!\n"))
        XCTAssertFalse(NoteMerge.clashes(base: base, ours: "one\ntwo!\nthree\n", theirs: "one\ntwo!\nthree\n"))
        XCTAssertTrue(NoteMerge.clashes(base: base, ours: "one\nmine\nthree\n", theirs: "one\ntheirs\nthree\n"))
        // Only the frontmatter differs: the newer side wins without asking.
        XCTAssertFalse(NoteMerge.clashes(base: "---\na: 1\n---\nbody\n", ours: "---\na: 2\n---\nbody\n", theirs: "---\na: 3\n---\nbody\n"))
    }

    func testUnchangedFileSaves() throws {
        try write("one\n")
        XCTAssertEqual(try vault.saveEdit("one two\n", to: "Note.md", base: "one\n"), .saved)
        XCTAssertEqual(try vault.read("Note.md"), "one two\n")
    }

    func testSeparateLinesMerge() throws {
        try write("one\ntwo\nthree!\n")
        let outcome = try vault.saveEdit("one!\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\nthree\n")
        XCTAssertEqual(outcome, .merged("one!\ntwo\nthree!\n"))
        XCTAssertEqual(try vault.read("Note.md"), "one!\ntwo\nthree!\n")
        XCTAssertEqual(try files(), ["Note.md"])
    }

    func testClashKeepsMineAndHandsTheirsBack() throws {
        try write("one\ntheirs\nthree\n")
        let outcome = try vault.saveEdit("one\nmine\nthree\n", to: "Note.md", base: "one\ntwo\nthree\n")
        XCTAssertEqual(outcome, .clash(theirs: "one\ntheirs\nthree\n"))
        XCTAssertEqual(try vault.read("Note.md"), "one\nmine\nthree\n")
        XCTAssertEqual(try files(), ["Note.md"], "no conflict copy")
    }

    func testKeepBothPutsMineFirst() {
        let both = NoteMerge.merge(base: "one\ntwo\nthree\n", ours: "one\nmine\nthree\n", theirs: "one\ntheirs\nthree\n", newer: .ours)
        XCTAssertEqual(both, "one\nmine\ntheirs\nthree\n")
    }
}
