import XCTest
@testable import Kore_Native

/// "New type" on the iPhone: its name, its schema, and the note it writes.
@MainActor
final class NewTypeTests: XCTestCase {
    private var root: URL!
    private var store: VaultStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("new-type-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func testASchemaNamesTheTypeUntilThePersonDoes() {
        var new = NewType()
        new.pick(TypePreset.all[0])
        XCTAssertEqual(new.name, "Project")
        new.pick(TypePreset.all[4])
        XCTAssertEqual(new.name, "Reading list")
        XCTAssertEqual(new.tag, "reading-list")
        new.name = "Books"
        new.pick(TypePreset.all[1])
        XCTAssertEqual(new.name, "Books")
    }

    func testANameThatIsTakenOrNoTagIsRefused() {
        var new = NewType(name: "Project")
        let project = NoteType(tag: "project", key: "project", icon: nil, folder: nil, summary: nil, properties: [], path: "tags/project.md")
        XCTAssertFalse(new.canCreate(among: [project]))
        XCTAssertTrue(new.canCreate(among: []))
        new.name = "2026!"
        XCTAssertNotNil(new.problem(among: []))
        new.name = "  "
        XCTAssertNil(new.problem(among: []))
        XCTAssertFalse(new.canCreate(among: []))
    }

    func testMakingATypeKeepsTheWordsOfItsTagNote() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        try "Words about books.\n".write(to: root.appendingPathComponent("tags/book.md"), atomically: true, encoding: .utf8)
        var new = NewType(name: "Book")
        new.preset = TypePreset.all[4]
        let key = try await store.create(new)
        XCTAssertEqual(key, "book")
        XCTAssertEqual(store.types.first { $0.key == "book" }?.properties.map(\.key), ["author", "status", "rating"])
        XCTAssertEqual(store.types.first { $0.key == "book" }?.symbol, "Sym-book", "with the schema's glyph")
        XCTAssertTrue(try store.vault.read("tags/book.md").contains("Words about books."))
    }
}
