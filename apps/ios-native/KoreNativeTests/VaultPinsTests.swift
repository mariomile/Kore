import XCTest
@testable import Kore_Native

// Pins in `.kore.json`, the contract Kore #876 shares with the Mac: an
// ordered `pinned` list of `{folder, label?}` or `{type}`, every other key
// kept, the file read again right before a write.

final class VaultPinsTests: XCTestCase {
    private var root: URL!
    private var file: URL { root.appendingPathComponent(".kore.json") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ json: String) throws { try json.write(to: file, atomically: true, encoding: .utf8) }

    private func read() throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    func testReadsTheOrderedList() throws {
        try write(#"{"pinned":[{"folder":"daily","label":"Daily"},{"type":"Person"},{"folder":"/Active/Projects/"},{"folder":""},{"nope":1},{"type":"person"}]}"#)
        let pins = VaultPin.load(root: root)
        XCTAssertEqual(pins.map(\.id), ["folder:daily", "type:person", "folder:Active/Projects"])
        XCTAssertEqual(pins.first?.label, "Daily")
    }

    func testNoFileIsNoPins() {
        XCTAssertEqual(VaultPin.load(root: root), [])
    }

    func testWriteKeepsEveryOtherKey() throws {
        try write(#"{"integrations":{"granola":{"folder":"Meetings"}},"theme":"ink","pinned":[{"type":"person"}]}"#)
        try VaultPin.update(root: root) { VaultPin.toggled(VaultPin(kind: .folder, target: "Inbox"), in: $0) }
        let saved = try read()
        XCTAssertEqual(saved["theme"] as? String, "ink")
        XCTAssertEqual(((saved["integrations"] as? [String: Any])?["granola"] as? [String: Any])?["folder"] as? String, "Meetings")
        XCTAssertEqual(saved["pinned"] as? [[String: String]], [["type": "person"], ["folder": "Inbox"]])
    }

    func testWriteReadsTheFileFirst() throws {
        // Another device pinned a folder after this one last read the file.
        try write(#"{"pinned":[{"type":"person"}]}"#)
        _ = VaultPin.load(root: root)
        try write(#"{"pinned":[{"type":"person"},{"folder":"Areas"}],"sync":true}"#)
        let next = try VaultPin.update(root: root) { VaultPin.toggled(VaultPin(kind: .type, target: "book"), in: $0) }
        XCTAssertEqual(next.map(\.id), ["type:person", "folder:Areas", "type:book"])
        XCTAssertEqual(try read()["sync"] as? Bool, true)
    }

    func testToggleAndMove() {
        let a = VaultPin(kind: .folder, target: "A"), b = VaultPin(kind: .type, target: "b"), c = VaultPin(kind: .folder, target: "C")
        XCTAssertEqual(VaultPin.toggled(b, in: [a, b, c]), [a, c])
        XCTAssertEqual(VaultPin.moved(c.id, onto: a.id, in: [a, b, c]), [c, a, b])
        XCTAssertEqual(VaultPin.moved(a.id, onto: c.id, in: [a, b, c]), [b, c, a])
        XCTAssertEqual(VaultPin.moved("folder:gone", onto: a.id, in: [a, b]), [a, b])
    }

    func testBrokenFileIsNotOverwritten() throws {
        try write("{ not json")
        XCTAssertThrowsError(try VaultPin.update(root: root) { $0 + [VaultPin(kind: .type, target: "person")] })
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ not json")
    }

    /// An older Kore writes back only the pins it knows: pages stand apart.
    func testPagesHaveTheirOwnList() throws {
        let page = VaultPin(kind: .page, target: "Pages/People.html")
        try VaultPin.update(root: root) { _ in [page, VaultPin(kind: .folder, target: "Inbox")] }
        let file = try XCTUnwrap(try? ConnectorSettingsStore.readVaultFile(root: root))
        XCTAssertEqual((file["pinned"] as? [Any])?.count, 1)
        XCTAssertEqual(file["pinnedPages"] as? [String], ["Pages/People.html"])
        XCTAssertEqual(VaultPin.load(root: root), [VaultPin(kind: .folder, target: "Inbox"), page])
        try VaultPin.update(root: root) { VaultPin.toggled(page, in: $0) }
        XCTAssertNil(try ConnectorSettingsStore.readVaultFile(root: root)["pinnedPages"])
    }
}
