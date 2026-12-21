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
        NoteText.summarize(text, path: path, naming: NoteNaming.load(root: root)).title
    }

    func testKoreVaultKeepsTheHeadingAsName() {
        XCTAssertFalse(ObsidianSettings(root: root).namesFilesByTitle)
        XCTAssertEqual(title("# Mario Miletta\n\nCV for Cohere.", "CVs/CV Adatum.md"), "Mario Miletta")
    }

    func testObsidianVaultNamesTheNoteByItsFile() throws {
        try obsidian()
        XCTAssertTrue(ObsidianSettings(root: root).namesFilesByTitle)
        XCTAssertEqual(title("# Mario Miletta\n\nCV for Cohere.", "CVs/CV Adatum.md"), "CV Adatum")
    }

    func testFrontmatterTitleStillNames() throws {
        try obsidian()
        XCTAssertEqual(title("---\ntitle: Cohere application\n---\n# Mario Miletta\n", "CVs/CV Adatum.md"), "Cohere application")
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
        XCTAssertFalse(ObsidianSettings(root: root).namesFilesByTitle)
    }

    func testTitleLineDiffers() throws {
        try obsidian()
        let naming = NoteNaming.load(root: root)
        XCTAssertTrue(naming.titleLineDiffers(heading: "Mario Miletta", name: "CV Adatum"))
        XCTAssertFalse(naming.titleLineDiffers(heading: "cv adatum", name: "CV Adatum"))
        XCTAssertFalse(naming.titleLineDiffers(heading: nil, name: "CV Adatum"))
        XCTAssertEqual(NoteText.leadingHeading("---\ntags: [cv]\n---\n\n# Mario Miletta\nText"), "Mario Miletta")
        XCTAssertNil(NoteText.leadingHeading("Intro line\n# Later heading"))
        XCTAssertFalse(NoteNaming(byFileName: false, daily: DailyLayout.load(root: root)).titleLineDiffers(heading: "Mario Miletta", name: "CV Adatum"))
    }

    /// The cases of packages/core's indexed-note.test.ts, word for word.
    func testTitlesAsTauri() throws {
        XCTAssertEqual(title("# Meeting Notes", "notes/meeting-notes.md"), "Meeting Notes")
        try obsidian()
        XCTAssertEqual(title("# Mario Miletta\n\nHead of Product", "Jobs/CV Adatum.md"), "CV Adatum")
        XCTAssertEqual(title("# mario miletta", "CRM/People/Mario Miletta.md"), "mario miletta")
        XCTAssertEqual(title("---\ntitle: Cohere CV\n---\n# Mario Miletta", "Jobs/CV Adatum.md"), "Cohere CV")
        XCTAssertEqual(title("---\ntitle: \"  \"\n---\n# Big idea", "Inbox/Idea.md"), "Idea")
        XCTAssertEqual(title("# Monday", "daily/2026-12-07.md"), "Monday")
        XCTAssertEqual(title("# Fresh idea", "01jf3z5w6k8m9n0p1q2r3s4t5v.md"), "Fresh idea")
        // The note of 19 Dec: one name in the list, on the page and in Rename.
        let path = "Knowledge/Product/Design/Desktop UI references.md", text = "# Web/Desktop app references\n\nLinks.\n"
        XCTAssertEqual(title(text, path), "Desktop UI references")
        XCTAssertEqual(NoteNaming.load(root: root).inlineTitle(text: text, name: "Desktop UI references", path: path), "Desktop UI references")
    }

    func testClaimsAsTauri() throws {
        func claims(_ path: String, _ source: String) -> [String] {
            IndexedNote(path: path, source: source, layout: NoteLayout.load(root: root)).claims.map { "\($0.key) \($0.tier)" }
        }
        // Tiers: 2 the title, 3 an alias, 4 the file name.
        XCTAssertEqual(claims("notes/meeting-notes.md", "# Meeting Notes"), ["meeting notes 2", "meeting-notes 4"])
        try obsidian()
        XCTAssertEqual(claims("Jobs/CV Adatum.md", "# Mario Miletta\n\nHead of Product"), ["mario miletta 3", "cv adatum 4"])
        XCTAssertEqual(claims("CRM/People/Mario Miletta.md", "# Mario Miletta"), ["mario miletta 2"])
        XCTAssertEqual(claims("Projects/Plan.md", "---\ntitle: Weekly Planning\n---\n# Plan"), ["weekly planning 2", "plan 4"])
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

    /// Two notes of one name in folders of one name: the hint goes up until
    /// they read apart.
    func testFolderHintsGoUpUntilTheyDiffer() {
        let hints = NoteNaming.folderHints([
            ("Input/Books/The Almanack.md", "The Almanack"),
            ("Input/Readwise/Books/The Almanack.md", "The Almanack"),
        ])
        XCTAssertEqual(hints, ["Input/Books/The Almanack.md": "Input › Books", "Input/Readwise/Books/The Almanack.md": "Readwise › Books"])
    }

    /// Each hint goes up only as far as its own note needs, and two notes in
    /// one folder, which no path tells apart, keep its name.
    func testFolderHintsGoUpOnlyAsFarAsNeeded() {
        let hints = NoteNaming.folderHints([
            ("Work/Captoo/Calls/a.md", "Weekly"), ("Work/Captoo/Calls/b.md", "Weekly"),
            ("Work/Buildrs/Notes/c.md", "Weekly"), ("Home/Notes/d.md", "Weekly"), ("Notes/e.md", "Weekly"), ("f.md", "Weekly"),
        ])
        XCTAssertEqual(hints, ["Work/Captoo/Calls/a.md": "Calls", "Work/Captoo/Calls/b.md": "Calls",
                               "Work/Buildrs/Notes/c.md": "Buildrs › Notes", "Home/Notes/d.md": "Home › Notes", "Notes/e.md": "Notes"])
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
