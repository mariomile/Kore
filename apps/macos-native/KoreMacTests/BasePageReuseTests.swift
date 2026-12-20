import XCTest
@testable import Kore_Native

/// A view saved in a base changes only its file (Astra report 07): the page
/// runs the new view over the notes it already read, unless they changed.
@MainActor
final class BasePageReuseTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("base-reuse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for n in 1...3 { try "# N\(n)\n".write(to: root.appendingPathComponent("N\(n).md"), atomically: true, encoding: .utf8) }
        try "views:\n  - type: table\n    name: All\n".write(to: root.appendingPathComponent("All.base"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func settle(_ page: BasePage, named name: String) async {
        for _ in 0..<200 where page.definition?.views.first?.name != name { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(page.definition?.views.first?.name, name, "the saved view landed")
    }

    func testRenamingAViewRunsItOverTheNotesReadBefore() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let page = BasePage(path: "All.base", store: store)
        await page.load(view: nil)
        XCTAssertEqual(page.database?.view.rows.count, 3)
        try page.state?.rename("0", to: "Renamed")
        await settle(page, named: "Renamed")
        XCTAssertEqual(page.notesReads, 1, "the notes were not read again")
        XCTAssertEqual(page.database?.view.rows.count, 3)
    }

    func testNotesThatChangedAreReadAgain() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let page = BasePage(path: "All.base", store: store)
        await page.load(view: nil)
        try "# N4\n".write(to: root.appendingPathComponent("N4.md"), atomically: true, encoding: .utf8)
        await store.load()
        try page.state?.rename("0", to: "Renamed")
        await settle(page, named: "Renamed")
        XCTAssertEqual(page.notesReads, 2, "a note came since: the notes are read again")
        XCTAssertEqual(page.database?.view.rows.count, 4)
    }
}
