import XCTest
@testable import Kore_Native

/// A base's views show the fields its engine read (second Astra report,
/// item 5): no second read of the row notes while nothing changed.
@MainActor
final class BaseValuesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("base-values-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for n in 1...3 { try write("N\(n)", status: "draft") }
        try "views:\n  - type: table\n    name: All\n".write(to: root.appendingPathComponent("All.base"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, status: String) throws {
        try "---\nstatus: \(status)\n---\n# \(name)\n".write(to: root.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
    }

    func testTheViewsShowWhatTheBaseReadWithoutOpeningTheNotes() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let page = BasePage(path: "All.base", store: store)
        await page.load(view: nil)
        let source = try XCTUnwrap(page.database.map(page.source))
        XCTAssertEqual(source.notes.count, 3)
        // Changed on disk behind the store's back: a read would see it.
        for n in 1...3 { try write("N\(n)", status: "changed") }
        let shown = await TypeSource.values(of: source.notes.map(\.path), in: store, source: source)
        XCTAssertEqual(shown?["N1.md"]?["status"], .string("draft"), "the base's own read, not the file again")
    }

    func testWithoutTheBasesReadTheNotesAreRead() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let page = BasePage(path: "All.base", store: store)
        await page.load(view: nil)
        var source = try XCTUnwrap(page.database.map(page.source))
        source.stored = nil
        try write("N1", status: "changed")
        let shown = await TypeSource.values(of: ["N1.md"], in: store, source: source)
        XCTAssertEqual(shown?["N1.md"]?["status"], .string("changed"))
    }
}
