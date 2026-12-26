import XCTest
@testable import Kore_Native

/// A type's collection lists the notes of the types that build on it
/// (`extends:`), as Tauri's tag-inheritance.ts `collectionTagKeys` does.
final class TypesThatBuildOnOthersTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (path, text) in [
            "tags/book.md": "---\nkore: tag\n---\n",
            "tags/novel.md": "---\nkore: tag\nextends: [\"#Book\"]\n---\n",
            "tags/saga.md": "---\nkore: tag\nextends: novel\n---\n",
            "tags/secret.md": "---\nkore: tag\nextends: [book]\nprivate: true\n---\n",
            "notes/atlas.md": "---\ntags: [book]\n---\n# Atlas\n",
            "notes/ferry.md": "---\ntags: [novel]\n---\n# Ferry\n",
            "notes/tides.md": "---\ntags: [saga/sea]\n---\n# Tides\n",
            "notes/both.md": "---\ntags: [book, novel]\n---\n# Both\n",
            "notes/hidden.md": "---\ntags: [secret]\n---\n# Through a private type\n",
            "notes/other.md": "---\ntags: [bookshop]\n---\n# Other\n",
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

    @MainActor func testATypeListsAndCountsTheTypesThatBuildOnIt() async {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let all: Set = ["notes/atlas.md", "notes/ferry.md", "notes/tides.md", "notes/both.md", "notes/hidden.md"]
        XCTAssertEqual(Set(store.notes(ofType: "book").map(\.path)), all)
        XCTAssertEqual(store.noteCount(ofType: "book"), all.count, "a note of both types counts once")
        XCTAssertEqual(Set(store.members(of: "book")), all)
        XCTAssertEqual(Set(store.notes(ofType: "book", ownOnly: true).map(\.path)), ["notes/atlas.md", "notes/both.md"])
        XCTAssertEqual(Set(store.notes(ofType: "saga").map(\.path)), ["notes/tides.md"], "never upwards")
    }

    func testALoopIsWalkedOnce() {
        func type(_ key: String, on parents: [String]) -> NoteType {
            NoteType(tag: key, key: key, icon: nil, folder: nil, summary: nil, properties: [], path: "tags/\(key).md", parents: parents)
        }
        let types = [type("a", on: ["b"]), type("b", on: ["a"]), type("c", on: ["b"])]
        XCTAssertEqual(types.building(on: "a"), ["b", "c"])
        XCTAssertEqual(types.building(on: "c"), [])
        XCTAssertEqual(types.tagsBuilding(on: "a"), "#b, #c")
        XCTAssertEqual(types.tagsBuilding(on: "c"), "")
        XCTAssertEqual(types.bases["c"].map(Set.init), ["a", "b"])
    }

    /// What an agent asks for leaves out a private definition, so its name
    /// never decides what it is told.
    func testTheChatFollowsOnlyDefinitionsItMayRead() throws {
        let tools = VaultTools(vault: Vault(root: root), allowPrivate: false)
        let listed = try tools.listCollection(tag: "book", sortBy: nil, descending: false, limit: 50).text
        for path in ["notes/atlas.md", "notes/ferry.md", "notes/tides.md", "notes/both.md"] { XCTAssertTrue(listed.contains(path), path) }
        XCTAssertFalse(listed.contains("notes/hidden.md"))
    }
}
