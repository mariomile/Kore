import XCTest
@testable import Kore_Native

/// The notes to follow around a note, as core, the CLI and Kore Cloud pick
/// them (fixtures/follow-parity.json), and as this vault's index gives them.
final class FollowNotesTests: XCTestCase {
    private struct Case: Decodable {
        struct Note: Decodable { let path: String, type: String?, updated: Int64, daily, replaced: Bool? }
        struct Edge: Decodable { let from, to: String, relation: String? }
        struct Follow: Decodable { let path, why: String }
        let name, center: String
        let notes: [Note]
        let edges: [Edge]
        let follow: [Follow]
    }

    private var vault: TestVault!
    override func setUpWithError() throws { vault = try TestVault() }
    override func tearDown() { vault.remove() }

    func testFollowsTheSameNotesAsCore() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/follow-parity.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: fixture))
        XCTAssertGreaterThan(cases.count, 5)
        for example in cases {
            let picks = FollowNotes.around(
                example.center,
                notes: example.notes.map { .init(path: $0.path, type: $0.type, updated: $0.updated, isDaily: $0.daily ?? false, isReplaced: $0.replaced ?? false) },
                edges: example.edges.map { NoteEdge(from: $0.from, to: $0.to, relation: $0.relation) })
            XCTAssertEqual(picks, example.follow.map { .init(path: $0.path, why: $0.why) }, example.name)
        }
    }

    func testTheIndexKnowsThePropertyALinkIsAValueOf() throws {
        try vault.write("Atlas.md", """
            ---
            "Main Contact": "[[Ada]]"
            team:
              - "[[Bea]]"
              - "[[Cleo]]"
            client: "[[Northwind]]"
            ---
            Notes with [[Dana]].
            """)
        for name in ["Ada", "Bea", "Cleo", "Northwind", "Dana"] { try vault.write("\(name).md", "# \(name)\n") }
        let edges = vault.vault.surroundings(of: "Atlas.md")?.edges ?? []
        XCTAssertEqual(edges, [
            NoteEdge(from: "Atlas.md", to: "Ada.md", relation: "Main Contact"),
            NoteEdge(from: "Atlas.md", to: "Bea.md", relation: "team"),
            NoteEdge(from: "Atlas.md", to: "Cleo.md", relation: "team"),
            NoteEdge(from: "Atlas.md", to: "Northwind.md", relation: "client"),
            NoteEdge(from: "Atlas.md", to: "Dana.md", relation: nil),
        ])
    }

    func testFollowsSkipPrivateReplacedAndDailyNotes() throws {
        try vault.write("Atlas.md", "---\nowner: \"[[Ada]]\"\nplan: \"[[Plan 1]]\"\nsecret: \"[[Diary]]\"\n---\n[[2026-01-02]] and [[Colors]]\n")
        try vault.write("Ada.md", "# Ada\n")
        try vault.write("Plan 1.md", "# Plan 1\n")
        try vault.write("Plan 2.md", "---\nsupersedes: \"[[Plan 1]]\"\n---\n# Plan 2\n")
        try vault.write("Diary.md", "---\nprivate: true\n---\n# Diary\n")
        try vault.write("daily/2026-01-02.md", "A day\n")
        try vault.write("Colors.md", "# Colors\n")
        try vault.write("Call.md", "---\ntags: [type/meeting]\nproject: \"[[Atlas]]\"\n---\n# Call\n")
        XCTAssertEqual(vault.vault.notesToFollow(from: "Atlas.md", allowPrivate: false), [
            .init(path: "Ada.md", why: "owner"),
            .init(path: "Call.md", why: "meeting, with this as project"),
            .init(path: "Colors.md", why: "linked in the text"),
        ])
        XCTAssertEqual(vault.vault.notesToFollow(from: "Plan 1.md", allowPrivate: false).first,
                       .init(path: "Plan 2.md", why: "newer version of this note"))
        XCTAssertTrue(vault.vault.notesToFollow(from: "Atlas.md", allowPrivate: true).contains(.init(path: "Diary.md", why: "secret")))
    }
}

/// A vault in a folder of its own, for tests that ask the index.
final class TestVault {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
    var vault: Vault { Vault(root: root) }

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func text(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    func remove() {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }
}
