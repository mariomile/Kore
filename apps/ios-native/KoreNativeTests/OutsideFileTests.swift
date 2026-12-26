import XCTest
@testable import Kore_Native

/// A file opened from outside the vault: read and written where it is, never
/// made again when it is gone, and copied into the vault without a change.
final class OutsideFileTests: XCTestCase {
    private var disk: URL!
    private var downloads: URL { disk.appendingPathComponent("Downloads") }
    private var vault: Vault { Vault(root: disk.appendingPathComponent("Vault")) }

    override func setUpWithError() throws {
        disk = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("outside-\(UUID().uuidString)")
        for folder in ["Downloads/pictures", "Vault/Projects"] {
            try FileManager.default.createDirectory(at: disk.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: disk) }

    private func write(_ text: String, _ path: String) throws -> URL {
        let url = disk.appendingPathComponent(path)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ path: String) throws -> String { try String(contentsOf: disk.appendingPathComponent(path), encoding: .utf8) }

    // MARK: What opens, and where

    func testKoreOpensItsOwnKindsOnly() {
        let kinds = ["a.md", "a.MARKDOWN", "a.txt", "a.pdf", "a.html", "a.canvas", "a.PNG"].map {
            OutsideFile(URL(fileURLWithPath: "/tmp/" + $0))?.kind
        }
        XCTAssertEqual(kinds, [.note, .note, .note, .pdf, .web, .canvas, .image])
        XCTAssertNil(OutsideFile(URL(fileURLWithPath: "/tmp/a.base")))
        XCTAssertNil(OutsideFile(URL(fileURLWithPath: "/tmp/a.zip")))
        XCTAssertNil(OutsideFile(URL(string: "https://example.com/a.md")!))
    }

    func testAFileOfTheVaultIsNotOutside() throws {
        let inside = try write("x", "Vault/Projects/a.md"), out = try write("x", "Downloads/a.md")
        XCTAssertEqual(vault.path(holding: inside), "Projects/a.md")
        XCTAssertNil(vault.path(holding: out))
        // A folder that only starts with the vault's name.
        XCTAssertNil(vault.path(holding: disk.appendingPathComponent("Vault 2/a.md")))
        XCTAssertNil(vault.path(holding: disk.appendingPathComponent("Vault/.kore/a.md")))
    }

    func testALinkToAFileOpensTheFileItself() throws {
        let real = try write("x", "Vault/Projects/a.md"), link = downloads.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let file = try XCTUnwrap(OutsideFile(link))
        XCTAssertEqual(vault.path(holding: file.url), "Projects/a.md")
    }

    // MARK: Edited in place

    func testAnEditIsSavedInTheFile() throws {
        let file = try XCTUnwrap(OutsideFile(write("one\n", "Downloads/a.md")))
        XCTAssertEqual(try file.home.read(file.path), "one\n")
        XCTAssertEqual(try file.home.saveEdit("one\ntwo\n", to: file.path, base: "one\n"), .saved)
        XCTAssertEqual(try text("Downloads/a.md"), "one\ntwo\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path).sorted(), ["a.md", "pictures"])
    }

    func testAnotherAppsLinesAreKept() throws {
        let file = try XCTUnwrap(OutsideFile(write("a\n\nb\n\nc\n", "Downloads/a.md")))
        _ = try write("a\n\nb\n\nc, theirs\n", "Downloads/a.md")
        XCTAssertEqual(try file.home.saveEdit("a, mine\n\nb\n\nc\n", to: file.path, base: "a\n\nb\n\nc\n"), .merged("a, mine\n\nb\n\nc, theirs\n"))
        XCTAssertEqual(try text("Downloads/a.md"), "a, mine\n\nb\n\nc, theirs\n")
    }

    func testASaveKeepsWhoMayReadTheFile() throws {
        let url = try write("one", "Downloads/a.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let file = try XCTUnwrap(OutsideFile(url))
        _ = try file.home.saveEdit("two", to: file.path, base: "one")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
    }

    func testTheSameLinesChangedTwiceAreAsked() throws {
        let file = try XCTUnwrap(OutsideFile(write("one, theirs\n", "Downloads/a.md")))
        XCTAssertEqual(try file.home.saveEdit("one, mine\n", to: file.path, base: "one\n"), .clash(theirs: "one, theirs\n"))
        XCTAssertEqual(try text("Downloads/a.md"), "one, mine\n")
    }

    #if canImport(Darwin)
    /// An app that writes while Kore waits for the file is merged, not written over.
    func testAWriteThatLandsWhileKoreWaitsIsKept() throws {
        let url = try write("a\n\nb\n\nc\n", "Downloads/a.md")
        let file = try XCTUnwrap(OutsideFile(url))
        let holding = expectation(description: "held"), saved = expectation(description: "saved")
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: nil) { place in
                holding.fulfill()
                Thread.sleep(forTimeInterval: 0.5)
                try? Data("a\n\nb\n\nc, theirs\n".utf8).write(to: place)
            }
        }
        wait(for: [holding], timeout: 5)
        DispatchQueue.global().async {
            _ = try? file.home.saveEdit("a, mine\n\nb\n\nc\n", to: file.path, base: "a\n\nb\n\nc\n")
            saved.fulfill()
        }
        wait(for: [saved], timeout: 5)
        XCTAssertEqual(try text("Downloads/a.md"), "a, mine\n\nb\n\nc, theirs\n")
    }

    func testTheVaultsFileIsKnownInAnyCase() throws {
        _ = try write("x", "Vault/Projects/a.md")
        let other = disk.appendingPathComponent("vault/projects/A.md")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: other.path), "this disk tells the cases apart")
        XCTAssertEqual(vault.path(holding: other), "Projects/a.md")
    }
    #endif

    func testALockedFileIsNeverWritten() throws {
        try XCTSkipIf(geteuid() == 0, "root may write anything")
        let url = try write("one", "Downloads/a.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let file = try XCTUnwrap(OutsideFile(url))
        XCTAssertThrowsError(try file.home.saveEdit("two", to: file.path, base: "one"))
        XCTAssertEqual(try text("Downloads/a.md"), "one")
    }

    func testAFileThatIsGoneIsNeverMadeAgain() throws {
        let url = try write("one", "Downloads/a.md")
        let file = try XCTUnwrap(OutsideFile(url))
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try file.home.saveEdit("two", to: file.path, base: "one"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testTextKoreCannotShowIsSaid() throws {
        let latin = downloads.appendingPathComponent("latin.txt")
        try Data([0x63, 0x61, 0x66, 0xE9]).write(to: latin)
        XCTAssertThrowsError(try XCTUnwrap(OutsideFile(latin)).text()) { XCTAssertEqual($0 as? OutsideFile.Trouble, .unreadable) }
        let long = try write(String(repeating: "a", count: OutsideFile.longest + 1), "Downloads/long.txt")
        XCTAssertThrowsError(try XCTUnwrap(OutsideFile(long)).text()) { XCTAssertEqual($0 as? OutsideFile.Trouble, .tooLong) }
        let gone = downloads.appendingPathComponent("gone.md")
        XCTAssertThrowsError(try XCTUnwrap(OutsideFile(gone)).text()) { XCTAssertEqual($0 as? OutsideFile.Trouble, .missing) }
    }

    // MARK: What it points to

    func testPicturesAreFoundBesideTheFileOnly() throws {
        let file = try XCTUnwrap(OutsideFile(write("", "Downloads/a.md")))
        _ = try write("png", "Downloads/pictures/map.png")
        _ = try write("png", "Vault/Projects/elsewhere.png")
        XCTAssertEqual(file.home.attachmentURL("pictures/map.png")?.path, downloads.appendingPathComponent("pictures/map.png").path)
        XCTAssertEqual(file.home.attachmentURL("../Vault/Projects/elsewhere.png")?.path, disk.appendingPathComponent("Vault/Projects/elsewhere.png").path)
        XCTAssertNil(file.home.attachmentURL("elsewhere.png"))
        XCTAssertNil(file.home.attachmentURL("https://example.com/map.png"))
    }

    func testALinkOpensTheFileBesideIt() throws {
        let file = try XCTUnwrap(OutsideFile(write("", "Downloads/a.md")))
        let other = try write("", "Downloads/Lake loop.md")
        XCTAssertEqual(file.linked("Lake loop")?.url.path, other.path)
        XCTAssertEqual(file.linked("Lake%20loop.md#Map|the map")?.url.path, other.path)
        XCTAssertNil(file.linked("Nothing here"))
    }

    /// A canvas is written whole after an edit: the file keeps its rights.
    func testAWholeFileIsReplacedWhereItIs() throws {
        let url = try write("{}", "Downloads/board.canvas")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let file = try XCTUnwrap(OutsideFile(url))
        try file.home.changeFile(file.path) { XCTAssertEqual($0, Data("{}".utf8)); return Data("{\"nodes\":[]}".utf8) }
        try file.home.changeFile(file.path) { _ in nil }
        XCTAssertEqual(try text("Downloads/board.canvas"), "{\"nodes\":[]}")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.folder.path).filter { $0.contains("board") }, ["board.canvas"])
    }

    // MARK: Add to vault

    func testTheLastFolderIsReadyWhileTheVaultHasIt() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "outside-\(UUID().uuidString)"))
        let recent = RecentFolders(defaults: defaults)
        let tree = FolderTree(folders: ["Inbox", "Projects"], notes: [], newNoteFolder: "Inbox")
        XCTAssertNil(recent.last(in: tree), "nothing went anywhere yet")
        recent.remember("Projects")
        XCTAssertEqual(recent.last(in: tree), "Projects")
        recent.remember("Deleted since")
        XCTAssertEqual(recent.last(in: tree), "Projects")
        recent.remember("")
        XCTAssertEqual(recent.last(in: tree), "", "the vault\u{2019}s top is a folder like any other")
    }

    func testTheCopyGoesInTheFolderAndTheOriginalStays() throws {
        let file = try XCTUnwrap(OutsideFile(write("%PDF", "Downloads/loop.pdf")))
        XCTAssertEqual(try file.copy(into: vault, folder: "Projects"), "Projects/loop.pdf")
        XCTAssertEqual(try file.copy(into: vault, folder: "Projects"), "Projects/loop 2.pdf")
        XCTAssertEqual(try file.copy(into: vault, folder: ""), "loop.pdf")
        XCTAssertEqual(try text("Vault/Projects/loop 2.pdf"), "%PDF")
        XCTAssertEqual(try text("Downloads/loop.pdf"), "%PDF")
    }

    func testTextBecomesANote() throws {
        let file = try XCTUnwrap(OutsideFile(write("v1.2\r\n", "Downloads/Notes v1.2.txt")))
        XCTAssertEqual(try file.copy(into: vault, folder: "Projects"), "Projects/Notes v1.2.md")
        XCTAssertEqual(try text("Vault/Projects/Notes v1.2.md"), "v1.2\r\n")
    }

    func testWhatIsOnScreenIsCopiedWhenTheOriginalIsGone() throws {
        let url = try write("old", "Downloads/a.md")
        let file = try XCTUnwrap(OutsideFile(url))
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try file.copy(into: vault, folder: ""))
        XCTAssertEqual(try file.copy(into: vault, folder: "", holding: Data("on screen".utf8)), "a.md")
        XCTAssertEqual(try text("Vault/a.md"), "on screen")
    }

    /// Text Kore has no way to show is still a file to keep, byte by byte.
    func testTextKoreCannotReadIsCopiedAsItIs() throws {
        let latin = Data([0x63, 0x61, 0x66, 0xE9])
        try latin.write(to: downloads.appendingPathComponent("latin.txt"))
        let file = try XCTUnwrap(OutsideFile(downloads.appendingPathComponent("latin.txt")))
        XCTAssertEqual(try file.copy(into: vault, folder: "Projects"), "Projects/latin.txt")
        XCTAssertEqual(try file.copy(into: vault, folder: "Projects", holding: latin), "Projects/latin 2.txt")
        XCTAssertEqual(try Data(contentsOf: vault.url(for: "Projects/latin 2.txt")), latin)
    }

    /// The note's pictures come along, or the copy would show none.
    func testTheNotesPicturesComeAlong() throws {
        _ = try write("map", "Downloads/pictures/map.png")
        _ = try write("lake", "Downloads/lake.png")
        try FileManager.default.createDirectory(at: vault.url(for: vault.attachmentFolder), withIntermediateDirectories: true)
        try Data("another lake".utf8).write(to: vault.url(for: vault.attachmentFolder + "/lake.png"))
        let body = "![Map](pictures/map.png)\n![[lake.png|300]]\n![](https://example.com/x.png)\n![[missing.png]]\n"
        let file = try XCTUnwrap(OutsideFile(write(body, "Downloads/a.md")))
        let copy = try file.copy(into: vault, folder: "Projects")
        let assets = vault.attachmentFolder
        XCTAssertEqual(try vault.read(copy), "![Map](\(assets)/map.png)\n![[\(assets)/lake-2.png|300]]\n![](https://example.com/x.png)\n![[missing.png]]\n")
        XCTAssertEqual(try text("Vault/\(assets)/map.png"), "map")
        XCTAssertEqual(try text("Vault/\(assets)/lake-2.png"), "lake")
        XCTAssertEqual(try text("Downloads/a.md"), body)
    }
}
