import XCTest
@testable import Kore_Native

// Kore #872 on the iPhone: in a vault that names files after titles, a note
// is named by its frontmatter title or its file, never by an H1 that says
// something else; lists show the folder beside notes that share a name.

final class NoteNamingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("naming-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func obsidian(_ json: String = "{}") throws {
        let folder = root.appendingPathComponent(".obsidian")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try json.write(to: folder.appendingPathComponent("app.json"), atomically: true, encoding: .utf8)
    }

    private func title(_ text: String, _ path: String) -> String {
        NoteText.summarize(text, fileName: NoteNaming.stem(path), path: path, naming: NoteNaming.load(root: root)).title
    }

    func testKoreVaultKeepsTheHeadingAsName() {
        XCTAssertFalse(NoteNaming.namesFilesByTitle(root: root))
        XCTAssertEqual(title("# Mario Miletta\n\nCV for Cohere.", "CVs/CV Cohere.md"), "Mario Miletta")
    }

    func testObsidianVaultNamesTheNoteByItsFile() throws {
        try obsidian()
        XCTAssertTrue(NoteNaming.namesFilesByTitle(root: root))
        XCTAssertEqual(title("# Mario Miletta\n\nCV for Cohere.", "CVs/CV Cohere.md"), "CV Cohere")
    }

    func testFrontmatterTitleStillNames() throws {
        try obsidian()
        XCTAssertEqual(title("---\ntitle: Cohere application\n---\n# Mario Miletta\n", "CVs/CV Cohere.md"), "Cohere application")
    }

    func testHeadingThatSaysTheFileNameIsTheName() throws {
        try obsidian()
        XCTAssertEqual(title("# heart framework\n", "Resources/HEART Framework.md"), "heart framework")
        XCTAssertEqual(title("# [[Resources/HEART Framework|HEART Framework]]\n", "Resources/HEART Framework.md"), "[[Resources/HEART Framework|HEART Framework]]")
    }

    func testDailyAndPlaceholderNotesKeepTheirHeading() throws {
        try obsidian()
        XCTAssertEqual(title("# Planning day\n", "daily/2026-12-08.md"), "Planning day")
        XCTAssertEqual(title("# Fresh idea\n", "01jf0zq4x8m2n3p4q5r6s7t8v9.md"), "Fresh idea")
    }

    func testBrokenAppJsonIsNotObsidianNaming() throws {
        try obsidian("not json")
        XCTAssertFalse(NoteNaming.namesFilesByTitle(root: root))
    }

    func testTitleLineDiffers() throws {
        try obsidian()
        let naming = NoteNaming.load(root: root)
        XCTAssertTrue(naming.titleLineDiffers(heading: "Mario Miletta", name: "CV Cohere"))
        XCTAssertFalse(naming.titleLineDiffers(heading: "cv cohere", name: "CV Cohere"))
        XCTAssertFalse(naming.titleLineDiffers(heading: nil, name: "CV Cohere"))
        XCTAssertEqual(NoteText.leadingHeading("---\ntags: [cv]\n---\n\n# Mario Miletta\nText"), "Mario Miletta")
        XCTAssertNil(NoteText.leadingHeading("Intro line\n# Later heading"))
        XCTAssertFalse(NoteNaming(byFileName: false, daily: DailyLayout.load(root: root)).titleLineDiffers(heading: "Mario Miletta", name: "CV Cohere"))
    }

    func testFolderHintsOnlyForSharedNames() {
        let hints = NoteNaming.folderHints([
            ("Captoo/Meetings.md", "Meetings"),
            ("DeepAgent/Meetings.md", "meetings"),
            ("Meetings.md", "Meetings"),
            ("Projects/Kore.md", "Kore"),
        ])
        XCTAssertEqual(hints, ["Captoo/Meetings.md": "Captoo", "DeepAgent/Meetings.md": "DeepAgent"])
    }

    func testNoteWithNoTitleLineShowsItsName() throws {
        let kore = NoteNaming.load(root: root)
        // No `#` line at all: the page draws the name, in any vault.
        XCTAssertEqual(title("Notes from the call.\n", "Calls/Weekly sync.md"), "Weekly sync")
        XCTAssertEqual(kore.inlineTitle(text: "Notes from the call.\n", name: "Weekly sync", path: "Calls/Weekly sync.md"), "Weekly sync")
        XCTAssertEqual(kore.inlineTitle(text: "---\ntitle: Sync\n---\nBody", name: "Sync", path: "Calls/Weekly sync.md"), "Sync")
        XCTAssertEqual(kore.inlineTitle(text: "", name: "Weekly sync", path: "Calls/Weekly sync.md"), "Weekly sync")
        // A title line that names the note, or one still being typed: none.
        XCTAssertNil(kore.inlineTitle(text: "# Weekly sync\nBody", name: "Weekly sync", path: "Calls/Weekly sync.md"))
        XCTAssertNil(kore.inlineTitle(text: "# ", name: "Untitled", path: "Untitled.md"))
        // A Kore vault keeps a differing heading as the name: none either.
        XCTAssertNil(kore.inlineTitle(text: "# Ada Lovelace\n", name: "Ada Lovelace", path: "CVs/CV Atlas.md"))
        // Daily notes and placeholder names draw their own header.
        XCTAssertNil(kore.inlineTitle(text: "Body", name: "2026-12-08", path: "daily/2026-12-08.md"))
        XCTAssertNil(kore.inlineTitle(text: "Body", name: "01jf0zq4x8m2n3p4q5r6s7t8v9", path: "01jf0zq4x8m2n3p4q5r6s7t8v9.md"))

        try obsidian()
        let obsidian = NoteNaming.load(root: root)
        XCTAssertEqual(obsidian.inlineTitle(text: "Notes from the call.\n", name: "Weekly sync", path: "Calls/Weekly sync.md"), "Weekly sync")
        XCTAssertEqual(obsidian.inlineTitle(text: "# Ada Lovelace\n", name: "CV Atlas", path: "CVs/CV Atlas.md"), "CV Atlas")
    }
}
