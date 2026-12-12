import XCTest
@testable import Kore_Native

/// Tauri #968: a `[[link]]` the list has no claim for is answered from the
/// files on disk, so the first read of a vault never makes an empty copy.
final class LinkLookupTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("link-lookup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String = "# x\n") throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testTitleCasedFileWithNothingListed() throws {
        try write("Knowledge/Growth Retention.md")
        XCTAssertEqual(Vault(root: root).lookupNoteFile(named: "growth retention"), .found("Knowledge/Growth Retention.md"))
    }

    func testPlaceholderIsUnavailableNotMissing() throws {
        try write("Projects/.Atlas.md.icloud", "stub")
        XCTAssertEqual(Vault(root: root).lookupNoteFile(named: "Atlas"), .placeholder("Projects/Atlas.md"))
    }

    func testSeveralMatchesAreAmbiguous() throws {
        try write("A/Plan.md")
        try write("B/plan.md")
        XCTAssertEqual(Vault(root: root).lookupNoteFile(named: "Plan"), .ambiguous(["A/Plan.md", "B/plan.md"]))
    }

    func testTemplatesAndHiddenFoldersAreLeftOut() throws {
        try write("templates/Meeting.md")
        try write(".trash/Meeting.md")
        XCTAssertEqual(Vault(root: root).lookupNoteFile(named: "Meeting"), .missing)
    }

    func testMissWhileReadingCreatesNothing() throws {
        XCTAssertEqual(LinkOpening.plan(listed: nil, onDisk: .missing, firstReadDone: false), .notYet)
        XCTAssertEqual(LinkOpening.plan(listed: nil, onDisk: .missing, firstReadDone: true), .create)
        XCTAssertEqual(LinkOpening.plan(listed: nil, onDisk: .found("A.md"), firstReadDone: false), .open("A.md"))
        XCTAssertEqual(LinkOpening.plan(listed: nil, onDisk: .ambiguous(["A/x.md", "B/x.md"]), firstReadDone: true), .open("A/x.md"))
        XCTAssertEqual(LinkOpening.plan(listed: nil, onDisk: .placeholder("A.md"), firstReadDone: true), .download("A.md"))
        XCTAssertEqual(LinkOpening.plan(listed: "L.md", onDisk: .missing, firstReadDone: false), .open("L.md"))
    }

    func testNotYetNotice() {
        XCTAssertEqual(LinkOpening.notYet("Growth"), "Kore is still preparing your notes. Try “Growth” again in a moment.")
    }
}
