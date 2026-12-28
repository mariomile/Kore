import XCTest
@testable import Kore_Native

/// A type's saved view shown in a note: one set of settings, wherever it is seen.
@MainActor
final class TypeViewsStoreTests: XCTestCase {
    private var root: URL!
    private var store: VaultStore!

    private static let project = """
        ---
        kore: tag
        owner: Lina
        properties:
          status:
            type: select
            options: [Active, Done]
        views:
          - id: active
            name: Active
            view: list
            filters:
              - key: status
                operator: is
                text: Active
          - id: lanes
            name: By status
            view: board
            group: status
        ---
        # project

        """

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("type-views-\(UUID().uuidString)")
        try write("tags/project.md", Self.project)
        try write("Atlas.md", "---\ntags: [project]\nstatus: Active\n---\n# Atlas\n")
        store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
    }

    override func tearDown() async throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func fence(_ body: String) throws -> CollectionFence { try XCTUnwrap(CollectionFence.parse(body)) }
    private var type: NoteType { get throws { try XCTUnwrap(store.type("project")) } }

    func testATypeKnowsItsViewsInOrder() throws {
        XCTAssertEqual(try type.views.map(\.name), ["Active", "By status"])
    }

    func testABlockDrawsWithItsSavedView() throws {
        let block = try fence("tag: project\nsaved: active\nview: board")
        let shown = store.shown(block)
        XCTAssertEqual(shown.view, .table, "a list is a table in a note")
        XCTAssertEqual(shown.filters.map(\.text), ["Active"])
        XCTAssertEqual(shown.saved, "active")
        let own = try fence("tag: project\nview: board")
        XCTAssertEqual(store.shown(own), own)
    }

    func testAChangeInOneBlockReachesEveryOther() throws {
        let block = try fence("tag: project\nsaved: active"), other = try fence("tag: project\nsaved: Active")
        var next = store.shown(block)
        next.sorts = [ViewSort(key: "status", ascending: true)]
        XCTAssertNil(try store.keep(next, for: block), "the note stays as it is")
        XCTAssertEqual(store.shown(other).sorts, next.sorts, "at once")
        let saved = store.vault.savedViews(of: try type)
        XCTAssertEqual(saved.first?.sorts, next.sorts)
        XCTAssertEqual(saved.first?.view, .list, "the layout nobody changed")
        XCTAssertNil(saved.first?.hidden, "nor the fields")
        XCTAssertEqual(saved.last, try type.views.last)
        XCTAssertTrue(try store.vault.read("tags/project.md").contains("owner: Lina\n"))
    }

    func testHiddenFieldsAndTheBoardsLanesGoToTheView() throws {
        let block = try fence("tag: project\nsaved: lanes")
        var next = store.shown(block)
        next.hidden = ["status"]
        XCTAssertNil(try store.keep(next, for: block))
        let view = try XCTUnwrap(store.vault.savedViews(of: try type).last)
        XCTAssertEqual(view.hidden, ["status"])
        XCTAssertEqual(view.group, "status")
        XCTAssertNil(view.tableGroup)
    }

    func testABlockOfItsOwnIsWrittenInTheNote() throws {
        let block = try fence("tag: project")
        var next = block
        next.view = .board
        XCTAssertEqual(try store.keep(next, for: block), next)
        XCTAssertEqual(store.vault.savedViews(of: try type).map(\.view), [.list, .board])
    }

    func testADeletedViewSaysSoAndNothingIsLost() throws {
        let block = try fence("tag: project\nsaved: gone\nview: board")
        XCTAssertEqual(store.view(of: block), .deleted)
        XCTAssertEqual(store.shown(block), block)
    }

    /// The view changed on the other device meanwhile: only what changed here is written.
    func testAChangeKeepsTheViewsWrittenMeanwhile() throws {
        try write("tags/project.md", Self.project.replacingOccurrences(of: "name: By status", with: "name: Lanes"))
        let block = try fence("tag: project\nsaved: active")
        var next = store.shown(block)
        next.filters = []
        XCTAssertNil(try store.keep(next, for: block))
        XCTAssertEqual(store.vault.savedViews(of: try type).map(\.name), ["Active", "Lanes"])
    }
}
