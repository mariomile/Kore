import XCTest
@testable import Kore_Native

/// The folder pages of a share and of New note: the tree, its counts, the
/// search's order and the recent folders.
final class FolderTreeTests: XCTestCase {
    private let tree = FolderTree(
        folders: ["Input", "Input/Videos", "Input/Clippings", "Input/Archive", "Active", "archive", "_system", "Empty", "Projects/Videos old"],
        notes: ["Home.md", "Input/a.md", "Input/Videos/b.md", "Input/Videos/2026/c.md", "Input/Clippings/d.md", "Active/e.md", "archive/Videos/f.md"],
        newNoteFolder: "notes"
    )

    func testLevelsPutSetAsideFoldersLast() {
        XCTAssertEqual(tree.subfolders(of: ""), ["Active", "Empty", "Input", "Projects", "_system", "archive"])
        XCTAssertEqual(tree.subfolders(of: "Input"), ["Input/Clippings", "Input/Videos", "Input/Archive"])
        XCTAssertEqual(tree.subfolders(of: "Input/Videos"), ["Input/Videos/2026"], "a folder known only by its notes")
        XCTAssertEqual(tree.subfolders(of: "Active"), [])
    }

    func testNestedListsEveryFolderUnderItsParent() {
        let small = FolderTree(folders: ["Home", "Home/Garden", "Work/Trail map/Print"], notes: [], newNoteFolder: "")
        XCTAssertEqual(small.nested().map { "\($0.depth) \($0.path)" }, ["0 Home", "1 Home/Garden", "0 Work", "1 Work/Trail map", "2 Work/Trail map/Print"])
        XCTAssertEqual(small.nested(excluding: "Work/Trail map").map(\.path), ["Home", "Home/Garden", "Work"], "a folder can't go into itself")
    }

    func testDetailLines() {
        XCTAssertEqual(tree.contents(of: "Input"), "3 folders \u{00B7} 4 notes", "notes at every depth")
        XCTAssertEqual(tree.contents(of: "Active"), "1 note")
        XCTAssertEqual(tree.contents(of: "Empty"), "No notes yet")
        XCTAssertEqual(tree.contents(of: ""), "The vault\u{2019}s top folder")
        XCTAssertEqual(tree.itself("Input"), "The folder itself \u{00B7} 1 note", "only the notes right in it")
        XCTAssertEqual(tree.itself("Empty"), "The folder itself")
        XCTAssertEqual(tree.place(of: "Input/Videos"), "Input \u{203A} Videos \u{00B7} 2 notes")
        XCTAssertEqual(tree.place(of: "Active"), "1 note", "a top-level folder shows only its count")
        XCTAssertEqual(tree.place(of: "Empty"), "No notes yet")
        let large = FolderTree(folders: [], notes: (0..<1904).map { "Input/\($0).md" }, newNoteFolder: "")
        XCTAssertEqual(large.contents(of: "Input"), "1,904 notes")
    }

    func testNames() {
        XCTAssertEqual(FolderTree.breadcrumb("Input/Videos"), "Input \u{203A} Videos")
        XCTAssertEqual(FolderTree.breadcrumb(""), "Vault")
        XCTAssertEqual(FolderTree.name(of: "Input/Videos"), "Videos")
        XCTAssertEqual(FolderTree.name(of: ""), "Vault")
    }

    func testSearchRanksTheNameThenTheDepthThenSetAside() {
        XCTAssertEqual(tree.search("videos"), ["Input/Videos", "Projects/Videos old", "Input/Videos/2026", "archive/Videos"])
        XCTAssertEqual(tree.search("vid inp"), ["Input/Videos", "Input/Videos/2026"], "every word is in the path")
        XCTAssertEqual(tree.search("CLÍP"), ["Input/Clippings"], "case and accents do not matter")
        XCTAssertEqual(tree.search("videos", under: "Input"), ["Input/Videos", "Input/Videos/2026"])
        XCTAssertEqual(tree.search("nothing"), [])
        XCTAssertEqual(tree.search("  "), [])
    }

    func testRecentFolders() throws {
        let suite = "FolderTreeTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentFolders(defaults: defaults)
        for folder in ["Active", "Gone", "Input/Videos", "Input/Clippings", "Input/Videos"] { recent.remember(folder) }
        XCTAssertEqual(recent.list(in: tree, chosen: "Input/Videos"), ["Input/Videos", "Input/Clippings", "Active"], "newest first, only the ones still there")
        XCTAssertEqual(recent.list(in: tree, chosen: "Empty"), ["Empty", "Input/Videos", "Input/Clippings"], "the chosen one leads, even empty")
    }

    func testTheVaultsOwnFolderFillsIn() throws {
        let suite = "FolderTreeTests.empty"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let tree = FolderTree(folders: ["inbox", "Input"], notes: [], newNoteFolder: "inbox")
        XCTAssertEqual(RecentFolders(defaults: defaults).list(in: tree, chosen: "Input"), ["Input", "inbox"])
    }

    func testLoadReadsEmptyFoldersAndLeavesAttachmentsOut() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["Input/Videos", "assets", ".obsidian"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try "# A\n".write(to: root.appendingPathComponent("Input/a.md"), atomically: true, encoding: .utf8)
        let tree = FolderTree.load(Vault(root: root))
        XCTAssertEqual(tree.subfolders(of: ""), ["Input"])
        XCTAssertEqual(tree.contents(of: "Input/Videos"), "No notes yet")
        XCTAssertEqual(tree.newNoteFolder, "notes")
    }
}
