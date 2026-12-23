import XCTest
@testable import Kore_Native

/// What Share in a note's menu hands over.
final class SharedNoteTests: XCTestCase {
    func testTheNoteIsReadWhenSharedAndWithoutItsProperties() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Boat.md")
        try "old".write(to: file, atomically: true, encoding: .utf8)
        let shared = SharedNote(vault: Vault(root: root), path: "Boat.md")
        try "---\nid: 1\n---\n\n# Boat\n\nPaint it.\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(shared.text, "# Boat\n\nPaint it.\n")
    }

    func testANoteThatIsGoneSharesNothing() {
        let nowhere = URL(fileURLWithPath: "/nonexistent-kore-vault", isDirectory: true)
        XCTAssertEqual(SharedNote(vault: Vault(root: nowhere), path: "Gone.md").text, "")
    }
}
