import XCTest
@testable import Kore_Native

/// The Mac's side of a file opened from Finder: its tab, the folder picker's
/// rows, what the app tells Finder it opens, and the watch on the file.
@MainActor
final class OutsidePageTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("outside-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: Tabs

    func testATabOnTheFileComesBackAfterARelaunch() throws {
        let tab = MacTab(route: .outside("/tmp/loop.pdf"))
        let back = try JSONDecoder().decode(MacTab.self, from: JSONEncoder().encode(tab))
        XCTAssertEqual(back.route, .outside("/tmp/loop.pdf"))
    }

    func testTheCopyTakesTheFilesPlaceInEveryPaneAndItsHistory() throws {
        let file = MacRoute.outside("/tmp/loop.pdf"), copy = MacRoute.file("Projects/loop.pdf")
        var tab = MacTab(route: file)
        let first = tab.focus
        tab.visit(.today)
        let second = tab.split(first, side: .right, route: file)
        tab = try XCTUnwrap(tab.turned { $0 == file ? copy : $0 })
        XCTAssertEqual(tab.pane(second)?.route, copy)
        XCTAssertEqual(tab.pane(first)?.route, .today)
        XCTAssertEqual(tab.pane(first)?.back, [copy])
    }

    // MARK: The folder picker

    private let tree = FolderTree(folders: ["Inbox", "Projects/Trail guide", "Projects/Website"], notes: [], newNoteFolder: "Inbox")

    func testThePickerStartsFromTheLastFolderThenListsThemAll() {
        let rows = FolderPickerRow.rows(in: tree, last: "Projects/Website", query: "")
        XCTAssertEqual(rows.map(\.folder), ["Projects/Website", "", "Inbox", "Projects", "Projects/Trail guide", "Projects/Website"])
        XCTAssertEqual(rows.map(\.depth), [0, 0, 0, 0, 1, 1])
        XCTAssertEqual(rows[0].note, "Projects \u{00B7} Last used")
        XCTAssertEqual(rows.map(\.icon), ["Folder", "Home", "Inbox", "Folder", "Folder", "Folder"])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "the last folder is listed twice, each row its own")
    }

    func testTypingFindsAFolderAtAnyDepth() {
        let rows = FolderPickerRow.rows(in: tree, last: "", query: "trail")
        XCTAssertEqual(rows.map(\.folder), ["Projects/Trail guide"])
        XCTAssertEqual(rows.first?.note, "Projects")
        XCTAssertEqual(FolderPickerRow.rows(in: tree, last: "", query: "nothing"), [])
    }

    // MARK: Finder

    /// Kore is offered for these files and never becomes their app by itself.
    func testKoreIsOfferedAndNeverTheDefault() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        XCTAssertEqual(types.count, 6)
        XCTAssertTrue(types.allSatisfy { $0["LSHandlerRank"] as? String == "Alternate" })
    }

    // MARK: The watch

    func testTheWatchSeesAWriteALockAndADeletion() throws {
        let url = root.appendingPathComponent("a.md")
        try Data("one".utf8).write(to: url)
        let watch = OutsideWatch(try XCTUnwrap(OutsideFile(url)))
        XCTAssertEqual(watch.state, .writable)
        watch.check()
        XCTAssertEqual(watch.revision, 0, "nothing changed")
        try Data("longer".utf8).write(to: url, options: .atomic)
        watch.check()
        XCTAssertEqual(watch.revision, 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        watch.check()
        XCTAssertEqual(watch.state, .readOnly)
        try FileManager.default.removeItem(at: url)
        watch.check()
        XCTAssertEqual(watch.state, .gone)
        XCTAssertEqual(watch.contents(), Data("longer".utf8), "what was open can still be added")
    }

    /// Another app's write reaches the page by itself.
    func testTheWatchHearsAnotherAppsSave() async throws {
        let url = root.appendingPathComponent("a.md")
        try Data("one".utf8).write(to: url)
        let watch = OutsideWatch(try XCTUnwrap(OutsideFile(url)))
        try Data("longer".utf8).write(to: url, options: .atomic)
        for _ in 0..<40 where watch.revision == 0 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(watch.revision, 1)
    }

    // MARK: The editor

    func testAFileOutsideTheVaultIsSavedWhereItIsAndKeepsNoAttachments() throws {
        let url = root.appendingPathComponent("a.md")
        try Data("one".utf8).write(to: url)
        let vault = Vault(root: root.appendingPathComponent("Vault"))
        let file = try XCTUnwrap(OutsideFile(url))
        let session = EditorSession(path: file.path, vault: vault, outside: file)
        XCTAssertEqual(session.vault.url(for: session.path).path, file.url.path)
        XCTAssertEqual(session.tools.root, vault.root)
        XCTAssertFalse(session.takesFiles())
        XCTAssertTrue(EditorSession(path: "a.md", vault: vault).takesFiles())
    }
}
