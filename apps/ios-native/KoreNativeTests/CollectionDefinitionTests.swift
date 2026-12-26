import XCTest
@testable import Kore_Native

/// Reusable collections: a definition read and written as Tauri's
/// collection-definition.ts does, and the notes it picks (reusable-collections.ts).
final class CollectionDefinitionTests: XCTestCase {
    /// As Tauri writes it, among fields and `kore:` keys of the note's own.
    private static let source = """
        ---
        owner: Lina
        koreCollection: true
        kore:
          pinnedView: board
          collection:
            version: 1
            sources:
              tags:
                - book
              relation:
                key: shelf
                target: "[[North shelf]]"
              include:
                - extra-1
              exclude: []
            create:
              tag: book
              properties:
                pages: 12
                shelf: "[[North shelf]]"
          theme: calm
        status: open
        ---
        # Reading

        The words stay.

        """

    func testADefinitionIsReadFromWhereTauriKeepsIt() {
        XCTAssertEqual(CollectionDefinition.parse(Self.source), CollectionDefinition(
            tags: ["book"], relation: .init(key: "shelf", target: "[[North shelf]]"), include: ["extra-1"], exclude: [],
            createTag: "book", createValues: ["pages": .number(12), "shelf": .string("[[North shelf]]")]))
        XCTAssertNil(CollectionDefinition.parse(Self.source.replacingOccurrences(of: "koreCollection: true\n", with: "")), "an ordinary note")
        XCTAssertNil(CollectionDefinition.parse(Self.source.replacingOccurrences(of: "version: 1", with: "version: 2")), "a later Kore's")
    }

    func testAChangeKeepsTheRestOfTheNote() throws {
        var rules = try XCTUnwrap(CollectionDefinition.parse(Self.source))
        XCTAssertEqual(rules.written(into: Self.source).flatMap(CollectionDefinition.parse), rules)
        rules.relation = nil
        rules.include = ["notes/a: b.md", "[[Two words]]", "2024"]
        rules.createTag = nil
        rules.createValues = [:]
        let next = try XCTUnwrap(rules.written(into: Self.source))
        XCTAssertEqual(CollectionDefinition.parse(next), rules)
        for kept in ["owner: Lina\n", "  pinnedView: board\n", "  theme: calm\n", "status: open\n---\n# Reading\n\nThe words stay.\n"] {
            XCTAssertTrue(next.contains(kept), "\(kept) in \(next)")
        }
        XCTAssertFalse(next.contains("relation:"))
    }

    func testAnOrdinaryNoteCanBecomeOne() throws {
        let rules = CollectionDefinition(tags: ["book"])
        for source in ["# Reading\n", "---\nstatus: open\n---\n# Reading\n", "---\nkore:\n  theme: calm\n---\n# Reading\n"] {
            let next = try XCTUnwrap(rules.written(into: source), source)
            XCTAssertEqual(CollectionDefinition.parse(next), rules)
            XCTAssertTrue(next.hasSuffix("---\n# Reading\n"))
        }
        XCTAssertNil(rules.written(into: "---\nkore: tag\n---\n"), "a type's definition is never overwritten")
    }

    // MARK: What it picks

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (path, text) in [
            "Reading.md": Self.source,
            "tags/book.md": "---\nkore: tag\nproperties:\n  - key: shelf\n    name: Shelf\n    type: relation\n---\n",
            "shelves/North shelf.md": "# North shelf\n",
            "notes/atlas.md": "---\ntags: [book]\nshelf: \"[[North shelf]]\"\n---\n# Atlas\n",
            "notes/ferry.md": "---\ntags: [book]\nshelf: [\"[[shelves/North shelf|North]]\", \"[[Elsewhere]]\"]\n---\n# Ferry\n",
            "notes/tides.md": "---\ntags: [book]\nshelf: \"[[Elsewhere]]\"\n---\n# Tides\n\nNear [[North shelf]].\n",
            "notes/loose.md": "---\nshelf: \"[[North shelf]]\"\n---\n# Loose\n",
            "notes/extra.md": "---\nid: extra-1\n---\n# Extra\n",
        ] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    @MainActor private func openStore() async -> VaultStore {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        _ = store.vault.linkSources(of: "Reading.md") // waits for the index
        return store
    }

    private let fence = CollectionFence(selection: .definition("[[Reading]]"))

    @MainActor private func picked(_ store: VaultStore) -> Set<String> { Set(store.selection(of: fence).notes.map(\.path)) }

    @MainActor func testItPicksTheTypeThatAlsoLinksAndTheNotesAddedByHand() async throws {
        let store = await openStore()
        let selection = store.selection(of: fence)
        XCTAssertEqual(selection.title, "Reading")
        XCTAssertEqual(Set(selection.notes.map(\.path)), ["notes/atlas.md", "notes/ferry.md", "notes/extra.md"])
        XCTAssertEqual(selection.properties.map(\.key), ["shelf"])
        XCTAssertEqual(selection.missing, [])

        // A relation alone takes every note that holds it.
        let reading = try XCTUnwrap(store.note(at: "Reading.md"))
        try store.changeCollection(reading) { $0.tags = []; $0.include = [] }
        XCTAssertEqual(picked(store), ["notes/atlas.md", "notes/ferry.md", "notes/loose.md"])

        // A relation to a note that is gone brings nothing in, and says so.
        try store.changeCollection(reading) { $0.relation?.target = "[[Gone]]" }
        XCTAssertEqual(picked(store), [])
        XCTAssertEqual(store.selection(of: fence).missing, ["[[Gone]]"])
        XCTAssertTrue(store.selection(of: CollectionFence(selection: .definition("notes/atlas.md"))).isLost, "an ordinary note is no collection")
    }

    @MainActor func testNotesAreAddedTakenOutAndMade() async throws {
        let store = await openStore()
        let reading = try XCTUnwrap(store.note(at: "Reading.md"))
        try store.remove("notes/atlas.md", fromCollection: reading)
        try store.remove("notes/extra.md", fromCollection: reading)
        XCTAssertEqual(picked(store), ["notes/ferry.md"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes/atlas.md").path))
        try store.add("notes/atlas.md", toCollection: reading)
        try store.add("notes/tides.md", toCollection: reading)
        XCTAssertEqual(picked(store), ["notes/atlas.md", "notes/ferry.md", "notes/tides.md"])
        let rules = try XCTUnwrap(CollectionDefinition.parse(store.vault.read("Reading.md")))
        XCTAssertEqual(rules.exclude, ["extra-1"], "a note is kept by its id")
        XCTAssertEqual(rules.include, ["notes/atlas.md", "notes/tides.md"])

        let made = try XCTUnwrap(try store.newNote(inCollection: reading))
        let values = Dictionary(uniqueKeysWithValues: NoteText.frontmatterValues(try store.vault.read(made.path)))
        XCTAssertEqual(values["pages"], .number(12))
        XCTAssertEqual(values["shelf"], .string("[[North shelf]]"))
        XCTAssertFalse(try XCTUnwrap(CollectionDefinition.parse(store.vault.read("Reading.md"))).include.contains(made.path), "its sources bring it")
        let elsewhere = try XCTUnwrap(try store.newNote(inCollection: reading, values: ["shelf": .string("[[Elsewhere]]")]))
        XCTAssertEqual(try XCTUnwrap(CollectionDefinition.parse(store.vault.read("Reading.md"))).include.last, elsewhere.path)
    }
}
