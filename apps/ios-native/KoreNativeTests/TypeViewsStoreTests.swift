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
        let lens = store.lens(of: try fence("tag: project\nsaved: active\nview: board"))
        XCTAssertEqual(lens.noteLayout, .table, "a list is a table in a note")
        XCTAssertEqual(lens.filters.map(\.text), ["Active"])
        XCTAssertEqual(store.lens(of: try fence("tag: project\nview: board")).view, .board)
    }

    func testAChangeInOneBlockReachesEveryOther() throws {
        let block = try fence("tag: project\nsaved: active"), other = try fence("tag: project\nsaved: Active")
        let sorts = [ViewSort(key: "status", ascending: true)]
        XCTAssertNil(try store.change(block) { $0.sorts = sorts }, "the note stays as it is")
        XCTAssertEqual(store.lens(of: other).sorts, sorts, "at once")
        let saved = store.vault.savedViews(of: try type)
        XCTAssertEqual(saved.first?.sorts, sorts)
        XCTAssertEqual(saved.first?.view, .list, "the layout nobody changed")
        XCTAssertNil(saved.first?.hidden, "nor the fields")
        XCTAssertEqual(saved.last, try type.views.last)
        XCTAssertTrue(try store.vault.read("tags/project.md").contains("owner: Lina\n"))
    }

    func testAnotherLayoutKeepsWhatTheViewHadForTheOthers() throws {
        let block = try fence("tag: project\nsaved: lanes")
        _ = try store.change(block) { $0.tableGroup = "area"; $0.start = "begins"; $0.zoom = .quarter }
        _ = try store.change(block) { $0.view = .timeline }
        _ = try store.change(block) { $0.view = .table }
        let view = try XCTUnwrap(store.vault.savedViews(of: try type).last)
        XCTAssertEqual([view.group, view.tableGroup, view.start], ["status", "area", "begins"])
        XCTAssertEqual(view.zoom, .quarter)
    }

    func testABlockOfItsOwnIsWrittenInTheNote() throws {
        let own = try XCTUnwrap(store.change(try fence("tag: project\ngroup: status")) { $0.view = .board })
        XCTAssertEqual(own.body, "tag: project\nview: board\ngroup: status")
        XCTAssertEqual(store.vault.savedViews(of: try type).map(\.view), [.list, .board])
    }

    func testADeletedViewSaysSo() throws {
        XCTAssertEqual(store.view(of: try fence("tag: project\nsaved: gone\nview: board")), .deleted)
    }

    /// The view changed on the other device meanwhile: only what changed here is written.
    func testAChangeKeepsWhatWasWrittenMeanwhile() throws {
        try write("tags/project.md", Self.project.replacingOccurrences(of: "text: Active", with: "text: Done").replacingOccurrences(of: "name: By status", with: "name: Lanes"))
        XCTAssertNil(try store.change(try fence("tag: project\nsaved: active")) { $0.sorts = [ViewSort(key: "status", ascending: true)] })
        let views = store.vault.savedViews(of: try type)
        XCTAssertEqual(views.map(\.name), ["Active", "Lanes"])
        XCTAssertEqual(views.first?.filters.map(\.text), ["Done"])
        XCTAssertEqual(views.first?.sorts.count, 1)
    }
}
