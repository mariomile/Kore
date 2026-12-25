import XCTest
@testable import Kore_Native

/// The Pinned shelf's order (getPinnedNotes): numbered pins by their number,
/// bare `pinned: true` after them by title, the rest left out.
final class PinnedOrderTests: XCTestCase {
    func testTheVaultsPinsComeInTheirOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pins-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        for (name, pin) in [("Zebra", "pinned: 0"), ("Apple", "pinned: 2"), ("Half", "pinned: 1.5"), ("banana", "pinned: true"), ("Cherry", "pinned: true"), ("Loose", "pinned: false")] {
            try "---\n\(pin)\n---\n# \(name)\n".write(to: root.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(Vault(root: root).listNotes().pinnedInOrder.map(\.title), ["Zebra", "Half", "Apple", "banana", "Cherry"])
    }

    /// A pinned day stands among the pinned notes and leaves with its pin,
    /// while no list of notes holds it (getPinnedNotes).
    @MainActor func testAPinnedDayStandsAmongThePinnedNotes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pinned-days-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("daily"), withIntermediateDirectories: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        for (path, text) in [("First.md", "---\npinned: 0\n---\n"), ("Second.md", "---\npinned: 2\n---\n"),
                             ("daily/2026-02-03.md", "---\npinned: 1\n---\nLisbon.\n"), ("daily/2026-02-04.md", "Porto.\n")] {
            try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        XCTAssertEqual(store.pinned.map(\.path), ["First.md", "daily/2026-02-03.md", "Second.md"])
        XCTAssertEqual(Set(store.notes.map(\.path)), ["First.md", "Second.md"], "a day is no row of the notes")

        store.showPinOrder(["daily/2026-02-03.md", "First.md", "Second.md"])
        XCTAssertEqual(store.pinned.map(\.path), ["daily/2026-02-03.md", "First.md", "Second.md"], "a drag moves it")

        store.didSave(path: "daily/2026-02-03.md", text: "Lisbon.\n")
        let opening = "---\npinned: true\n---\nPorto.\n\n" + String(repeating: "Words. ", count: 60)
        store.didSave(path: "daily/2026-02-04.md", text: opening)
        XCTAssertEqual(store.pinned.map(\.path), ["First.md", "Second.md", "daily/2026-02-04.md"], "pinned and unpinned as saved")
        XCTAssertEqual(store.isPinned(note: "daily/2026-02-03.md"), false)

        let version = store.notesVersion
        store.didSave(path: "daily/2026-02-04.md", text: opening + "The river.")
        XCTAssertEqual(store.notesVersion, version, "typing in a pinned day redraws no list")

        try "---\npinned: 1.5\n---\nLisbon again.\n".write(to: root.appendingPathComponent("daily/2026-02-03.md"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: root.appendingPathComponent("daily/2026-02-04.md"))
        try "Porto.\n".write(to: root.appendingPathComponent("daily/2026-02-05.md"), atomically: true, encoding: .utf8)
        await store.notesChangedOnDisk(["daily/2026-02-03.md", "daily/2026-02-05.md"], removed: ["daily/2026-02-04.md"])
        XCTAssertEqual(store.pinned.map(\.path), ["First.md", "daily/2026-02-03.md", "Second.md"], "as sync wrote them")
    }
}
