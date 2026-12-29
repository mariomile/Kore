import XCTest
@testable import Kore_Native

/// The watch on the vault's folder, once nobody holds it any more.
@MainActor
final class VaultWatcherTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-watcher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// macOS went on calling watchers that were gone, and the app closed at
    /// the next change in the folder. Many of them, so one is sure to be hit.
    func testAWatcherLetGoHearsNothingMore() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        for _ in 0..<50 {
            let watcher = VaultWatcher(store: store)
            watcher.start()
        }
        var taken = 0
        store.onTakenAway = { _ in taken += 1 }
        for name in 0..<20 { try Data("x".utf8).write(to: root.appendingPathComponent("\(name).txt")) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(taken, 0)
    }
}
