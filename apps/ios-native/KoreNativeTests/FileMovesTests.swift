import XCTest
@testable import Kore_Native

/// What a person does by hand to a live page, a canvas or a file: another
/// name, another folder, the trash, and back.
@MainActor
final class FileMovesTests: XCTestCase {
    private var root: URL!
    private var store: VaultStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
    }

    override func tearDown() async throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ files: [String: String]) throws {
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        store.vault.index?.refresh()
    }

    private func text(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "<gone>" }

    private static let page = """
    <!doctype html><head><title>Quiet</title>
    <meta content='{"reads":{"types":["project"]},"name":"Quiet projects","changes":{"tasks":true}}' name="kore:page"></head><body><h1>Quiet projects</h1></body>
    """

    private func name(of path: String) -> String? {
        guard case .live(let manifest) = LivePageFile(html: text(path)) else { return nil }
        return manifest.name
    }

    // MARK: Live pages

    func testARenamedPageChangesOnlyTheNameInItsMark() throws {
        try write(["Pages/Quiet.html": Self.page])
        let name = #"Tom & "Ada's" <projects> &quot;"#
        try store.renameLivePage("Pages/Quiet.html", to: name)
        guard case .live(let now) = LivePageFile(html: text("Pages/Quiet.html")), case .live(let before) = LivePageFile(html: Self.page) else { return XCTFail("still a live page") }
        XCTAssertEqual(now.name, name)
        XCTAssertEqual(now.reads, before.reads)
        XCTAssertEqual(now.changes, before.changes)
        XCTAssertTrue(text("Pages/Quiet.html").hasSuffix(#" name="kore:page"></head><body><h1>Quiet projects</h1></body>"#), "the page itself is as it was")
    }

    func testAFileWithNoMarkIsNotRenamed() throws {
        try write(["a.html": "<html><body>Hello</body></html>"])
        XCTAssertThrowsError(try store.renameLivePage("a.html", to: "B"))
        XCTAssertEqual(text("a.html"), "<html><body>Hello</body></html>")
    }

    func testARenamedPageKeepsItsPreviousVersionUnderTheNewName() throws {
        try write(["Quiet.html": Self.page])
        let memory = LivePageMemory(page: "Quiet.html", vault: store.vaultID)
        defer { memory.forget() }
        memory.opened(Self.page.replacingOccurrences(of: "<h1>", with: "<h2>"))
        memory.opened(Self.page)
        try store.renameLivePage("Quiet.html", to: "Asleep")
        let renamed = text("Quiet.html")
        XCTAssertTrue(memory.version(before: renamed)?.contains("<h2>") == true, "the version before, not the old name")
        memory.opened(renamed)
        let before = try XCTUnwrap(memory.version(before: renamed))
        XCTAssertTrue(before.contains("<h2>"), "opening it under its new name costs no version")
        XCTAssertEqual(LivePageFile(html: before), LivePageFile(html: renamed), "and it goes by its name of now")
    }

    func testUndoBringsBackAPageWithItsPinPermissionsAndVersions() async throws {
        try write(["Quiet.html": Self.page, "Other.html": Self.page])
        let memory = LivePageMemory(page: "Quiet.html", vault: store.vaultID), reads = LivePageManifest.Scope(types: ["project"])
        defer { memory.forget() }
        memory.allow(reads)
        memory.opened("one")
        store.pin(VaultPin(kind: .page, target: "Quiet.html"))
        store.pin(VaultPin(kind: .page, target: "Other.html"))
        let gone = try await store.trashFile("Quiet.html")
        XCTAssertEqual(text("Quiet.html"), "<gone>")
        XCTAssertFalse(memory.allows(reads), "a new page in its place has to ask")
        XCTAssertEqual(store.pins.map(\.target), ["Other.html"])
        let isBack = await store.restoreFile(gone)
        XCTAssertTrue(isBack)
        XCTAssertEqual(text("Quiet.html"), Self.page)
        XCTAssertTrue(memory.allows(reads))
        XCTAssertEqual(memory.version(before: "two"), "one")
        XCTAssertEqual(store.pins.map(\.target), ["Quiet.html", "Other.html"], "pinned where it was")
    }

    func testAMovedPageKeepsItsPinAndPermissions() async throws {
        try write(["Quiet.html": Self.page, "Other.html": Self.page])
        let reads = LivePageManifest.Scope(types: ["project"]), moved = LivePageMemory(page: "Pages/Quiet.html", vault: store.vaultID)
        defer { moved.forget() }
        LivePageMemory(page: "Quiet.html", vault: store.vaultID).allow(reads)
        store.pin(VaultPin(kind: .page, target: "Quiet.html"))
        store.pin(VaultPin(kind: .page, target: "Other.html"))
        _ = try await store.moveFile("Quiet.html", toFolder: "Pages")
        XCTAssertTrue(moved.allows(reads))
        await store.pinWrites.last?.value
        XCTAssertEqual(store.pins.map(\.target), ["Pages/Quiet.html", "Other.html"])
        XCTAssertEqual(VaultPin.load(root: root).map(\.target), ["Pages/Quiet.html", "Other.html"], "in the vault’s file too")
    }

    func testSyncHearsOfAFileMovedTrashedAndPutBack() async throws {
        try write(["photo.png": "one"])
        var told: [String] = []
        store.onLocalChange = { told += $0 ?? [] }
        _ = try await store.moveFile("photo.png", toFolder: "Trips")
        XCTAssertEqual(told, ["photo.png", "Trips/photo.png"])
        let since = store.fileMoves.count
        let gone = try await store.trashFile("Trips/photo.png")
        XCTAssertTrue(store.place(of: "Trips/photo.png", since: since).hasPrefix(".trash/"), "a page open on it leaves")
        _ = await store.restoreFile(gone)
        XCTAssertEqual(told.suffix(2), ["Trips/photo.png", "Trips/photo.png"])
    }

    func testTheShelfListsEveryPageByNameAndRefusesASecondOfOne() async throws {
        try write(["b.html": Self.page, "Deep/a.html": Self.page.replacingOccurrences(of: "Quiet projects\"", with: "Asleep\""), "c.html": "<html></html>"])
        store.pages.list()
        for _ in 0..<200 where !store.pages.isRead { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.pages.all.map(\.name), ["Asleep", "Quiet projects"])
        XCTAssertEqual(store.pages.problem("quiet PROJECTS", for: "Deep/a.html"), "There’s already a live page with this name.")
        XCTAssertNil(store.pages.problem("quiet PROJECTS", for: "b.html"), "its own name, in other capitals")
        XCTAssertNil(store.pages.problem("Awake", for: "b.html"))
    }

    // MARK: Canvases and files

    private static let board = #"{"nodes":[],"edges":[]}"#

    func testARenamedCanvasTakesItsLinksAlong() async throws {
        try write(["Work/Plan.canvas": Self.board, "L.md": "![[Work/Plan.canvas]] and [[Plan.canvas|the plan]]"])
        let path = try await store.renameCanvas("Work/Plan.canvas", to: " Route map.canvas ")
        XCTAssertEqual(path, "Work/Route map.canvas")
        XCTAssertEqual(text(path), Self.board)
        XCTAssertEqual(text("L.md"), "![[Work/Route map.canvas]] and [[Route map.canvas|the plan]]")
    }

    /// The trash question counts the notes a trashed file would leave with a
    /// dead link, not only those that draw it.
    func testANoteThatOnlyLinksAFileCounts() async throws {
        try write(["Maps/Quay.canvas": Self.board, "Maps/Pier.canvas": Self.board, "Other/Pier.canvas": Self.board,
                   "Path.md": "See [[Maps/Quay.canvas]].", "Name.md": "See [[quay.canvas|the quay]] and ![[Quay.canvas]]", "Cover.md": "---\nmap: \"[[/Maps/Quay.canvas]]\"\n---\n",
                   "Not.md": "[[Maps/Pier.canvas]], [[Quay]] and `[[Maps/Quay.canvas]]`"])
        let linked = await store.notesShowing(file: "Maps/Quay.canvas")
        XCTAssertEqual(linked, 3)
        let now = try await store.renameCanvas("Maps/Quay.canvas", to: "North quay")
        let still = await store.notesShowing(file: now)
        XCTAssertEqual(still, 3, "right after its links were written again")
        let twin = await store.notesShowing(file: "Maps/Pier.canvas")
        XCTAssertEqual(twin, 1)
    }

    func testACanvasCannotTakeANameItsFolderHas() {
        let existing = ["Work/Plan.canvas", "Work/Map.canvas", "Other.canvas"]
        XCTAssertEqual(CanvasLibrary.problem("map", renaming: "Work/Plan.canvas", existing: existing), "There’s already a canvas with this name in Work.")
        XCTAssertNil(CanvasLibrary.problem("PLAN", renaming: "Work/Plan.canvas", existing: existing))
        XCTAssertNil(CanvasLibrary.problem("Other", renaming: "Work/Plan.canvas", existing: existing))
        XCTAssertEqual(CanvasLibrary.problem("a/b", renaming: "Work/Plan.canvas", existing: existing), "Canvas names cannot contain /, \\, or :.")
    }

    func testAMovedPhotoIsStillShownAndAClashIsSaid() async throws {
        try write(["photo.png": "one", "Trips/plan.pdf": "p", "plan.pdf": "q", "L.md": "![[photo.png]] ![](/photo.png)", "M.md": "no picture"])
        let shown = await store.notesShowing(file: "photo.png")
        XCTAssertEqual(shown, 1)
        let path = try await store.moveFile("photo.png", toFolder: "Trips")
        XCTAssertEqual(path, "Trips/photo.png")
        XCTAssertEqual(text("L.md"), "![[photo.png]] ![](/Trips/photo.png)", "a bare name finds it anywhere")
        let still = await store.notesShowing(file: path)
        XCTAssertEqual(still, 1)
        do {
            _ = try await store.moveFile("plan.pdf", toFolder: "Trips")
            XCTFail("Trips has one")
        } catch { XCTAssertEqual(error.localizedDescription, "Trips already has “plan.pdf”.") }
        XCTAssertEqual(text("plan.pdf"), "q")
    }

    func testATrashedFileComesBackUnlessItsPlaceIsTaken() async throws {
        try write(["photo.png": "one"])
        var trashed = try await store.trashFile("photo.png")
        XCTAssertEqual(text("photo.png"), "<gone>")
        var isBack = await store.restoreFile(trashed)
        XCTAssertTrue(isBack)
        XCTAssertEqual(text("photo.png"), "one")
        trashed = try await store.trashFile("photo.png")
        try write(["photo.png": "two"])
        isBack = await store.restoreFile(trashed)
        XCTAssertFalse(isBack)
        XCTAssertEqual(text("photo.png"), "two")
    }
}
