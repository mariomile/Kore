import XCTest
@testable import Kore_Native

/// "Remove type…": only the type's definition goes to the vault's trash, the
/// question says what stays, and Undo puts everything back.
final class TypeRemovalTests: XCTestCase {
    private var root: URL!

    private let project = "---\nkore: tag\nfolder: Work/Projects\ntemplate: templates/Project.md\nproperties:\n  - key: status\n    name: Status\n    type: text\nviews:\n  - id: all\n    name: Everything\n    view: table\n---\n# Project\n"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (path, text) in [
            "tags/project.md": project,
            "tags/client.md": "---\nkore: tag\nextends: project\n---\n",
            "tags/recipe.md": "---\nkore: tag\nfolder: Kitchen\ntemplate: templates/Gone.md\n---\n# Recipe\n\nHow I write recipes.\n",
            "templates/Project.md": "## Goal\n",
            "Work/Projects/atlas.md": "---\ntags: [project]\nstatus: Active\n---\n# Atlas\n",
            "Work/Projects/deep.md": "---\ntags: [project/sea]\n---\n# Deep\n",
            "notes/acme.md": "---\ntags: [client]\nstatus: Signed\n---\n# Acme\n",
            ".kore.json": #"{"pinned":[{"folder":"notes"},{"type":"project","label":"Mine"},{"folder":"Work"}]}"#,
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

    @MainActor private func loaded() async -> VaultStore {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        return store
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    @MainActor func testTheQuestionSaysWhatStaysAndWhatGoes() async throws {
        let store = await loaded()
        let asked = store.removal(of: try XCTUnwrap(store.type("project")))
        XCTAssertEqual(asked.title, "Remove the Project type?")
        XCTAssertEqual(asked.message(), "Your 2 notes stay as they are and keep the #project tag. The type goes to Trash with its views and settings. "
            + "The Client type stops getting properties from it; the values in your notes stay. The Projects folder and the Project template stay.")
    }

    @MainActor func testTheQuestionNamesOnlyWhatExists() async throws {
        let store = await loaded()
        let asked = store.removal(of: try XCTUnwrap(store.type("recipe")))
        XCTAssertEqual(asked.message(), "No notes use it. The type goes to Trash with its views, its settings and the text in its note.")
        let one = store.removal(of: try XCTUnwrap(store.type("client")))
        XCTAssertEqual(one.message(connector: "Granola"),
                       "Your 1 note stays as it is and keeps the #client tag. The type goes to Trash with its views and settings. Granola is on and makes it again with its next note.")
    }

    @MainActor func testRemovingTakesOnlyTheDefinitionAndUndoPutsItAllBack() async throws {
        let store = await loaded()
        let type = try XCTUnwrap(store.type("project"))
        let note = text("Work/Projects/atlas.md")

        let removed = try await store.remove(type)
        XCTAssertNil(store.type("project"))
        XCTAssertNil(text("tags/project.md"))
        XCTAssertEqual(text(removed.trashed), project, "the definition waits in the trash")
        XCTAssertEqual(text("Work/Projects/atlas.md"), note, "a note of the type is not touched")
        XCTAssertNotNil(text("templates/Project.md"))
        XCTAssertEqual(store.pins.map(\.id), ["folder:notes", "folder:Work"])

        let back = await store.putBack(removed)
        XCTAssertTrue(back)
        XCTAssertEqual(text("tags/project.md"), project)
        XCTAssertEqual(store.type("project"), type)
        XCTAssertEqual(store.pins.map(\.id), ["folder:notes", "type:project", "folder:Work"])
        XCTAssertEqual(store.pins[1].label, "Mine")
        await store.pinWrite?.value
        XCTAssertEqual(VaultPin.load(root: root), store.pins, "every device reads them so")
    }

    /// Made again meanwhile (a connector's next note): the new one stays.
    @MainActor func testUndoNeverWritesOverATypeMadeAgain() async throws {
        let store = await loaded()
        let removed = try await store.remove(try XCTUnwrap(store.type("project")))
        let again = "---\nkore: tag\n---\n# Project\n"
        try again.write(to: root.appendingPathComponent("tags/project.md"), atomically: true, encoding: .utf8)
        let back = await store.putBack(removed)
        XCTAssertFalse(back)
        XCTAssertEqual(text("tags/project.md"), again)
        XCTAssertNotNil(text(removed.trashed), "the old one is still in the trash")
        await store.pinWrite?.value
    }

    /// Move to Trash on the definition's own note ends the type too.
    @MainActor func testTheTypeGoesWithItsNote() async throws {
        let store = await loaded()
        _ = try await store.trash(try XCTUnwrap(store.vault.summary(of: "tags/client.md")))
        for _ in 0..<100 where store.type("client") != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(store.type("client"))
    }

    func testAPinGoesBackAmongPinsThatChanged() {
        let pin = { (name: String) in VaultPin(kind: .folder, target: name) }
        let type = VaultPin(kind: .type, target: "project")
        let order = ["folder:A", "folder:B", "type:project", "folder:C"]
        XCTAssertEqual(VaultPin.placed(type, in: [pin("C"), pin("A")], orderedAs: order).map(\.id), ["folder:C", "folder:A", "type:project"])
        XCTAssertEqual(VaultPin.placed(type, in: [pin("C"), pin("D")], orderedAs: order).map(\.id), ["type:project", "folder:C", "folder:D"])
        XCTAssertEqual(VaultPin.placed(type, in: [type, pin("A")], orderedAs: order).map(\.id), ["type:project", "folder:A"])
    }
}
