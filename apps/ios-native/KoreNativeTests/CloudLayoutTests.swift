import XCTest
@testable import Kore_Native

/// The Mac's layout, read from Kore Cloud, decides names and folders in a
/// vault that arrived without its `.obsidian/`.
final class CloudLayoutTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func layout(daily: String = "Journal", source: String = "obsidian", attachments: String? = "Files", notes: String = "Inbox", names: String = "title", templates: String = "Templates", day: String = "Templates/Day.md") -> CloudLayout {
        CloudLayout(dailyFolder: daily, dailyFormat: "DD-MM-YYYY", dailyTemplate: day, attachmentFolder: attachments, newNoteFolder: notes,
                    noteFileNames: names, templatesFolder: templates, templateDateFormat: "DD/MM", templateTimeFormat: nil, obsidian: source == "obsidian", dailySource: source)
    }

    private func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func testItDecidesFoldersAndNames() throws {
        XCTAssertTrue(try layout().save(root: root))
        let vault = Vault(root: root)
        XCTAssertEqual(vault.attachmentFolder, "Files")
        XCTAssertEqual(vault.newNoteFolder, "Inbox")
        XCTAssertEqual(try vault.createNote(titled: "My Idea", in: vault.newNoteFolder, text: "# My Idea\n"), "Inbox/My Idea.md")
        XCTAssertEqual(DailyLayout.load(root: root).folder, "Journal")
        XCTAssertEqual(DailyLayout.load(root: root).format, "DD-MM-YYYY")
        XCTAssertEqual(NoteTemplates.Layout.load(root: root).dailyTemplate, "Templates/Day.md")
        XCTAssertTrue(NoteLayout.load(root: root).isTemplate("Templates/Day.md"))
        let text = "# Web/Desktop app references\n"
        XCTAssertEqual(NoteText.summarize(text, path: "Design/Desktop UI references.md", naming: .load(root: root)).title, "Desktop UI references")
    }

    func testWithoutItNothingChanges() {
        let vault = Vault(root: root)
        XCTAssertEqual(vault.attachmentFolder, "assets")
        XCTAssertEqual(vault.newNoteFolder, "notes")
        XCTAssertFalse(NoteNaming.load(root: root).byFileName)
    }

    func testTheVaultsOwnObsidianSettingsWin() throws {
        try write(#"{"attachmentFolderPath":"Own"}"#, to: ".obsidian/app.json")
        _ = try layout().save(root: root)
        XCTAssertEqual(Vault(root: root).attachmentFolder, "Own")
    }

    func testDailyNotesSetHereWinAndAGuessDoesNot() throws {
        _ = try layout().save(root: root)
        try write(#"{"daily":{"folder":"Guess","format":"YYYY-MM-DD","detected":true}}"#, to: ".kore.json")
        XCTAssertEqual(DailyLayout.load(root: root).folder, "Journal")
        try write(#"{"daily":{"folder":"Mine","format":"YYYY-MM-DD"}}"#, to: ".kore.json")
        XCTAssertEqual(DailyLayout.load(root: root).folder, "Mine")
    }

    func testAFolderOutsideTheVaultIsNeverUsed() throws {
        _ = try layout(attachments: "../Out", notes: "../../Out").save(root: root)
        XCTAssertEqual(Vault(root: root).attachmentFolder, "assets")
        XCTAssertEqual(Vault(root: root).newNoteFolder, "notes")
        _ = try layout(attachments: "").save(root: root)
        XCTAssertEqual(Vault(root: root).attachmentFolder, "assets")
    }

    func testTemplatesOutsideTheVaultAreNeverUsed() throws {
        for bad in ["../../Out", "", "/", ".hidden", "a//b"] {
            _ = try layout(templates: bad, day: bad).save(root: root)
            XCTAssertEqual(NoteTemplates.Layout.load(root: root).folder, "templates", bad)
            XCTAssertEqual(NoteTemplates.Layout.load(root: root).dailyTemplate, "templates/daily.md", bad)
            XCTAssertEqual(NoteLayout.load(root: root).templates, "templates", bad)
        }
        _ = try layout(templates: "Templates/", day: "Templates/Day").save(root: root)
        XCTAssertTrue(NoteLayout.load(root: root).isTemplate("Templates/Day.md"))
        XCTAssertEqual(NoteTemplates.Layout.load(root: root).dailyTemplate, "Templates/Day.md")
    }

    func testAnOlderWorkerForgetsWhatAnotherSaid() throws {
        XCTAssertFalse(try CloudLayout.forget(root: root))
        _ = try layout().save(root: root)
        XCTAssertTrue(try CloudLayout.forget(root: root))
        XCTAssertEqual(Vault(root: root).attachmentFolder, "assets")
    }

    /// Recorded before the Mac's folder was known, and not transcribed yet.
    @MainActor func testAMemoInTheOldFolderStillWaits() throws {
        let memo = AudioMemoIdentity.make(at: Date())
        try write("audio", to: memo.audioPath(in: "assets"))
        _ = try layout().save(root: root)
        XCTAssertEqual(AudioMemos.pending(in: Vault(root: root)), [memo])
        XCTAssertEqual(AudioMemos.audioPath(memo, vault: Vault(root: root)), memo.audioPath(in: "assets"))
    }

    func testOnlyChosenSettingsCount() {
        XCTAssertTrue(layout().isVaultOwn)
        XCTAssertTrue(layout(source: "custom").isVaultOwn)
        XCTAssertFalse(layout(source: "kore").isVaultOwn)
        XCTAssertFalse(layout(source: "files").isVaultOwn)
    }

    func testKoresOwnLayoutStaysKores() throws {
        _ = try layout(daily: "daily", source: "kore", attachments: nil, notes: "notes", names: "slug").save(root: root)
        XCTAssertEqual(Vault(root: root).attachmentFolder, "assets")
        XCTAssertEqual(try Vault(root: root).createNote(titled: "My Idea", in: "notes", text: "# My Idea\n"), "notes/my-idea.md")
    }

    /// The index answers by the new names without the app starting again.
    func testANewLayoutIsReadAgain() throws {
        try write("# Web/Desktop app references\n", to: "Design/Desktop UI references.md")
        let vault = Vault(root: root)
        XCTAssertEqual(vault.listNotes().map(\.title), ["Web/Desktop app references"])
        _ = try layout().save(root: root)
        Vault.wrote(CloudLayout.file(root))
        XCTAssertEqual(vault.listNotes().map(\.title), ["Desktop UI references"])
    }
}
