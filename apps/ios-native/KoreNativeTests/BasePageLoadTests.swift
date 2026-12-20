import XCTest
@testable import Kore_Native

/// Base loads overlap, one per vault change (Astra report 06): whichever
/// read ends last, the page shows what the newest load read.
@MainActor
final class BasePageLoadTests: XCTestCase {
    func testOnlyTheNewestOfOverlappingLoadsLands() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("base-load-\(UUID().uuidString)", isDirectory: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        for folder in ["A", "B"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            for n in 1...3 { try "# \(folder)\(n)\n".write(to: root.appendingPathComponent("\(folder)/\(folder)\(n).md"), atomically: true, encoding: .utf8) }
        }
        let base = root.appendingPathComponent("Pick.base")
        func pick(_ folder: String) throws {
            try "views:\n  - type: table\n    name: All\n    filters: file.inFolder(\"\(folder)\")\n".write(to: base, atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()

        for _ in 0..<10 {
            try pick("A")
            let page = BasePage(path: "Pick.base", store: store)
            async let first: Void = page.load(view: nil)
            try pick("B")
            async let second: Void = page.load(view: nil)
            _ = await (first, second)
            let folders = Set(page.database?.view.rows.map { ($0.path as NSString).deletingLastPathComponent } ?? [])
            XCTAssertEqual(folders, ["B"], "the newest load's base wins")
        }
    }

    func testTheViewAskedForSurvivesANewerLoad() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("base-view-\(UUID().uuidString)", isDirectory: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# One\n".write(to: root.appendingPathComponent("One.md"), atomically: true, encoding: .utf8)
        try "views:\n  - type: table\n    name: All\n  - type: table\n    name: Mine\n"
            .write(to: root.appendingPathComponent("Pick.base"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()

        let page = BasePage(path: "Pick.base", store: store)
        async let opened: Void = page.load(view: "Mine")
        async let changed: Void = page.load(view: nil)
        _ = await (opened, changed)
        XCTAssertEqual(page.database?.view.name, "Mine")
    }

    /// Saving a view changes only the base's file: the notes are read again
    /// only once the vault's own changed.
    func testASavedViewRunsOverTheNotesAlreadyRead() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("base-reuse-\(UUID().uuidString)", isDirectory: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# One\n".write(to: root.appendingPathComponent("One.md"), atomically: true, encoding: .utf8)
        try "views:\n  - type: table\n    name: All\n    filters: file.ext == \"md\"\n"
            .write(to: root.appendingPathComponent("Pick.base"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let page = BasePage(path: "Pick.base", store: store)
        await page.load(view: nil)
        XCTAssertEqual(page.notesReads, 1)

        let shown = page.revision
        try XCTUnwrap(page.state).change { $0.name = "Every note" }
        for _ in 0..<100 where page.revision == shown { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(page.database?.view.name, "Every note")
        XCTAssertEqual(page.database?.view.rows.map(\.path), ["One.md"])
        XCTAssertEqual(page.notesReads, 1, "the notes read first stand")

        try "# Two\n".write(to: root.appendingPathComponent("Two.md"), atomically: true, encoding: .utf8)
        await store.load()
        await page.load(view: nil)
        XCTAssertEqual(page.database?.view.rows.count, 2)
        XCTAssertEqual(page.notesReads, 2)
    }
}
