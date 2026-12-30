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
          - name: Status
            key: status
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

    // MARK: New views, and where they show

    func testANewViewOfATypeWithNoneKeepsTheOneItHad() throws {
        try write("tags/idea.md", "---\nkore: tag\n---\n# idea\n")
        let idea = NoteType(tag: "idea", key: "idea", icon: nil, folder: nil, summary: nil, properties: [], path: "tags/idea.md")
        let added = try store.addView(SavedView(id: "", name: SavedView.newName, view: .table), to: idea)
        let views = store.vault.savedViews(of: idea)
        XCTAssertEqual(views.map(\.name), ["Table", "New view"])
        XCTAssertEqual(added.fence.body, "tag: idea\nsaved: \(try XCTUnwrap(views.last).id)")
    }

    func testABlockTakenApartKeepsItsNameAndCanBeSavedAgain() throws {
        let shared = try fence("tag: project\nsaved: active")
        let own = shared.detached(as: store.lens(of: shared))
        XCTAssertEqual(own.body, "tag: project\nname: Active\nfilter: status = Active")
        XCTAssertEqual(CollectionFence.parse(own.body), own)
        XCTAssertTrue(own.isOnlyHere)
        XCTAssertEqual(store.title(of: own), "Active")
        let saved = try store.saveView(of: own, in: try type)
        XCTAssertEqual(saved.view.name, "Active 2")
        XCTAssertEqual(saved.view.filters.map(\.text), ["Active"])
        XCTAssertEqual(store.view(of: saved.fence), .saved(try XCTUnwrap(try type.views.last)))
    }

    func testAllNotesIsAChoiceOfItsOwn() throws {
        let all = try fence("tag: project\nsaved: active").showing(nil)
        XCTAssertEqual(all.body, "tag: project")
        XCTAssertEqual(store.title(of: all), "All notes")
        XCTAssertFalse(all.isOnlyHere)
        XCTAssertEqual(try fence("tag: project\nview: board\nfilter: status = Active").ownName, "Board")
    }

    func testTheNotesThatShowAViewAreCounted() async throws {
        let type = try type, active = try XCTUnwrap(type.views.first)
        try write("One.md", "# One\n\n```collection\ntag: project\nsaved: active\n```\n")
        try write("Two.md", "# Two\n\n```collection\ntag: project\nsaved: Active\n```\n\n```collection\ntag: project\nsaved: active\n```\n")
        try write("Other.md", "# Other\n\nThe tag I saved: active\n\n```collection\ntag: project\nsaved: lanes\n```\n")
        for path in ["One.md", "Two.md", "Other.md"] { store.noteChangedOnDisk(path) }
        let before = await store.notesShowing(active, of: type)
        XCTAssertEqual(before, 2)
        try store.show(active, of: type, in: "Atlas.md")
        XCTAssertTrue(try store.vault.read("Atlas.md").hasSuffix("# Atlas\n\n```collection\ntag: project\nsaved: active\n```\n"))
        let after = await store.notesShowing(active, of: type)
        XCTAssertEqual(after, 3)
    }

    func testADeletedViewComesBackToItsPlace() throws {
        let type = try type
        let state = TypeViewState(type: type, saved: type.views) { try self.store.changeViews(of: type, $0) }
        let gone = try XCTUnwrap(try state.delete("active"))
        XCTAssertEqual(state.saved.map(\.id), ["lanes"])
        try state.restore(gone.view, at: gone.place)
        XCTAssertEqual(state.saved.map(\.id), ["active", "lanes"])
        XCTAssertEqual(state.current.id, "active")
    }

    func testEveryViewIsDrawnSmall() async throws {
        let glances = await store.glances(of: try type)
        XCTAssertEqual(glances.mapValues(\.count), ["": 1, "active": 1, "lanes": 1])
    }

    func testSeveralValuesOfAFieldAreAskedForTogether() throws {
        var view = try XCTUnwrap(type.views.first)
        view.toggle("Done", in: "status")
        XCTAssertTrue(view.asks(for: "Active", in: "status") && view.asks(for: "Done", in: "status"))
        view.toggle("Active", in: "status")
        XCTAssertFalse(view.asks(for: "Active", in: "status"))
        XCTAssertTrue(view.asks(for: "Done", in: "status"))
    }

    func testAnEmptyNameChangesNothing() throws {
        try store.renameView("lanes", to: "  Lanes ", of: type)
        XCTAssertEqual(try type.views.last?.name, "Lanes")
        try store.renameView("lanes", to: " ", of: type)
        XCTAssertEqual(try type.views.last?.name, "Lanes")
    }

    func testAViewSaysWhatItFiltersBy() throws {
        let properties = try type.properties
        var view = SavedView(id: "v", name: "V", view: .table)
        XCTAssertEqual(view.filterWords(properties), "None")
        view.toggle("Active", in: "status")
        XCTAssertEqual(view.filterWords(properties), "Status: Active")
        view.filters.append(view.filters[0])
        XCTAssertEqual(view.filterWords(properties), "2 filters")
    }

    func testANewNoteInABlockHasWhatItsViewAsksFor() throws {
        var view = SavedView(id: "v", name: "V", view: .table)
        view.toggle("Active", in: "status")
        let source = store.selection(of: CollectionFence(selection: .tag(try type.tag)))
        let plain = try XCTUnwrap(store.newNote(in: source, fitting: view))
        XCTAssertEqual(store.vault.frontmatter(of: [plain.path])[plain.path]?["status"], .string("Active"))
        let given = try XCTUnwrap(store.newNote(in: source, fitting: view, values: ["status": .string("Done")]))
        XCTAssertEqual(store.vault.frontmatter(of: [given.path])[given.path]?["status"], .string("Done"), "a board's lane wins")
    }

    func testUndoingAChangeKeepsTheNameGivenSince() throws {
        let before = try XCTUnwrap(type.views.first)
        try store.changeViews(of: type) { try $0.change("active") { $0.view = .board } }
        try store.renameView("active", to: "Now", of: type)
        try store.restoreSettings(of: before, in: type)
        let view = try XCTUnwrap(type.views.first)
        XCTAssertEqual(view.name, "Now")
        XCTAssertEqual(view.view, before.view)
        XCTAssertEqual(view.filters, before.filters)
    }

    func testAViewSaysWhereItShows() throws {
        let view = try XCTUnwrap(type.views.first), type = try type
        XCTAssertEqual(view.reach(of: type, notes: nil), "Saved in “Active”: \(type.name) page.")
        XCTAssertEqual(view.reach(of: type, notes: 1), "Saved in “Active”: \(type.name) page and 1 note.")
        XCTAssertEqual(view.reach(of: type, notes: 3), "Saved in “Active”: \(type.name) page and 3 notes.")
    }

    func testSearchFindsAViewByItsNameOrItsType() async throws {
        let types = [try type]
        XCTAssertEqual(types.views(named: "act").map(\.title), ["Active"])
        XCTAssertEqual(types.views(named: "stat").map(\.title), ["By status"])
        XCTAssertEqual(types.views(named: "proj").map(\.title), ["Active", "By status"])
        XCTAssertTrue(types.views(named: "zebra").isEmpty)
        let hit = try XCTUnwrap(types.views(named: "act").first)
        let rows = await store.rows(of: hit.type, in: hit.view)
        XCTAssertEqual(rows.map(\.note.path), ["Atlas.md"])
    }
}
