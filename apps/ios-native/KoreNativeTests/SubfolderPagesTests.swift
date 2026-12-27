import XCTest
@testable import Kore_Native

/// "Show notes from subfolders" is remembered per folder: it goes where its
/// folder goes, and a new folder never finds the choice of an old one.
@MainActor
final class SubfolderPagesTests: XCTestCase {
    private var store: VaultStore!
    private var root: URL!
    private var suite: UserDefaults!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for path in ["Work/Plan.md", "Work/Clients/Ada.md", "Workshop/Tools.md"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "# A note\n".write(to: file, atomically: true, encoding: .utf8)
        }
        suite = UserDefaults(suiteName: root.lastPathComponent)
        SubfolderPages.defaults = suite
        store = VaultStore(vault: Vault(root: root), id: root.lastPathComponent)
        await store.load()
    }

    override func tearDown() async throws {
        SubfolderPages.defaults = .standard
        suite.removePersistentDomain(forName: root.lastPathComponent)
        try? FileManager.default.removeItem(at: root)
    }

    private var on: [String] { SubfolderPages.folders(in: suite.string(forKey: SubfolderPages.key) ?? "").sorted() }

    private func turnOn(_ folders: String...) {
        suite.set(SubfolderPages.stored(Set(folders)), forKey: SubfolderPages.key)
    }

    func testARenamedFolderTakesItsChoiceAlong() async throws {
        turnOn("Work", "Work/Clients", "Workshop")
        try await store.moveFolder("Work", to: "Archive/Old work")
        XCTAssertEqual(on, ["Archive/Old work", "Archive/Old work/Clients", "Workshop"])
    }

    func testARenamedFolderThatWasOffLeavesNothingBehind() async throws {
        turnOn("Workshop")
        try await store.moveFolder("Work", to: "Archive")
        XCTAssertEqual(on, ["Workshop"])
    }

    func testATrashedFolderIsForgotten() async throws {
        turnOn("Work", "Work/Clients", "Workshop")
        try await store.trashFolder("Work")
        XCTAssertEqual(on, ["Workshop"])
    }
}
