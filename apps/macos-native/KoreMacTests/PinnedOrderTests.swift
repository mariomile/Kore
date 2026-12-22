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
}
