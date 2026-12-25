import XCTest
@testable import Kore_Native

/// Views in a type's settings: the rows are the type's own views, a missing
/// layout is one tap away, and nothing reaches the note before Save.
final class TypeViewsEditTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private let live = SavedView(id: SavedView.liveID, name: "Table", view: .table, sorts: [ViewSort(key: "author", ascending: true)])

    private func book(_ rest: String = "") throws -> TypeDefinition {
        let text = "---\nkore: tag\nproperties:\n  - name: Author\n    key: author\n    type: text\n\(rest)---\nBooks I read.\n"
        try text.write(to: root.appendingPathComponent("tags/book.md"), atomically: true, encoding: .utf8)
        return vault.typeDefinition("book")
    }

    private var note: String { get throws { try vault.read("tags/book.md") } }

    private func edit(_ draft: TypeDefinition, layouts: [SavedView.Layout] = SavedView.Layout.allCases) -> TypeViewsEdit {
        TypeViewsEdit(of: draft, live: live, layouts: layouts)
    }

    private static let saved = """
    views:
      - id: one
        name: Shelf
        view: table
      - id: two
        name: Reading now
        view: board
        group: state
        filters:
          - key: author
            operator: contains
            text: "Ada"
      - id: three
        name: Covers
        view: grid

    """

    func testTheRowsAreTheTypesOwnViewsInOrder() throws {
        let draft = try book(Self.saved), views = edit(draft)
        XCTAssertEqual(views.views(in: draft).map(\.name), ["Shelf", "Reading now", "Covers"])
        XCTAssertEqual(views.missing(in: draft), [.list, .calendar, .timeline])
        XCTAssertEqual(views.present(in: draft), [.table, .board, .grid])
    }

    func testANewTypesNameChangesItsLiveViewAndKeepsUndo() throws {
        var draft = try book()
        var views = edit(draft)
        let board = views.add(.board, to: &draft)
        views.remove(board, from: &draft)
        views.follow(SavedView(id: SavedView.liveID, name: "Grid", view: .grid), in: draft)
        XCTAssertEqual(views.views(in: draft).map(\.name), ["Grid"])
        views.undoRemove(in: &draft)
        XCTAssertEqual(draft.views.map(\.name), ["Grid", "Board"])
        views.follow(live, in: draft)
        XCTAssertEqual(draft.views.map(\.name), ["Grid", "Board"], "rows already changed stay")
    }

    func testATypeWithoutSavedViewsListsTheOneItsPageShows() throws {
        var draft = try book()
        let original = draft
        var views = edit(draft)
        XCTAssertEqual(views.views(in: draft).map(\.name), ["Table"])
        let grid = views.add(.grid, to: &draft)
        XCTAssertEqual(draft.views.map(\.name), ["Table", "Grid"])
        XCTAssertEqual(draft.views[0].sorts, live.sorts, "the live view is saved as it was shown")
        XCTAssertNotEqual(draft.views[0].id, SavedView.liveID)
        XCTAssertEqual(views.savedLive(in: draft), draft.views[0].id)
        views.remove(grid, from: &draft)
        XCTAssertNil(views.savedLive(in: draft))
        XCTAssertEqual(draft, original, "back where it started: nothing to save")
    }

    func testSaveWritesTheViewsAndLeavesTheRestOfTheNote() throws {
        var draft = try book("summary: \"A 'quoted' line\"\n" + Self.saved)
        let before = try note
        try vault.save(draft)
        XCTAssertEqual(try note, before, "nothing changed, nothing written")

        var views = edit(draft)
        views.remove("three", from: &draft)
        views.rename("one", to: "  All books ", in: &draft)
        views.move("two", by: -1, in: &draft)
        try vault.save(draft)
        let expected = """
        ---
        kore: tag
        properties:
          - name: Author
            key: author
            type: text
        summary: "A 'quoted' line"
        views:
          - id: two
            name: Reading now
            view: board
            group: state
            filters:
              - key: author
                operator: contains
                text: "Ada"
          - id: one
            name: All books
            view: table
        ---
        Books I read.

        """
        XCTAssertEqual(try note, expected)
    }

    func testAViewMadeElsewhereMeanwhileStaysWhenTheViewsWereNotTouched() throws {
        var draft = try book()
        _ = try book(Self.saved)
        draft.icon = "icon:book"
        try vault.save(draft)
        XCTAssertEqual(vault.typeDefinition("book").views.map(\.name), ["Shelf", "Reading now", "Covers"])
    }

    func testACalendarBringsItsDateAndTakesItAway() throws {
        var draft = try book()
        var views = edit(draft)
        let calendar = views.add(.calendar, to: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author", "Date"])
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Placed by Date, a new property")
        let timeline = views.add(.timeline, to: &draft)
        XCTAssertEqual(draft.properties.count, 2, "the timeline uses the same date")

        views.remove(calendar, from: &draft)
        XCTAssertEqual(draft.properties.count, 2, "the timeline still needs it")
        views.remove(timeline, from: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author"])
        views.undoRemove(in: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author", "Date"])
        XCTAssertEqual(draft.views.map(\.name), ["Table", "Timeline"])
        XCTAssertNil(views.removed)

        draft.properties[1].name = "Published"
        views.remove(timeline, from: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author", "Published"], "an edited property is the user's")
    }

    func testAViewUsesThePropertyOfATypeThisOneBuildsOn() throws {
        try "---\nkore: tag\nproperties:\n  - name: Due\n    key: due\n    type: date\n---\n"
            .write(to: root.appendingPathComponent("tags/work.md"), atomically: true, encoding: .utf8)
        var draft = try book("extends:\n  - work\n")
        var views = edit(draft)
        views.types = vault.noteTypes()
        views.add(.calendar, to: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author"], "the page already places by Due")
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Placed by Due")
    }

    func testUndoBringsBackThePropertyLostSince() throws {
        var draft = try book()
        var views = edit(draft)
        let calendar = views.add(.calendar, to: &draft), timeline = views.add(.timeline, to: &draft)
        views.remove(calendar, from: &draft)
        views.setLayout(timeline, .grid, in: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author"])
        views.undoRemove(in: &draft)
        XCTAssertEqual(draft.properties.map(\.name), ["Author", "Date"])
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Placed by Date, a new property")
    }

    func testABoardBringsAStatusUnderAFreeName() throws {
        var draft = try book()
        draft.properties.append(TypeProperty(name: "Status", key: "status", type: "text"))
        var views = edit(draft)
        views.add(.board, to: &draft)
        XCTAssertEqual(draft.properties.last?.name, "Status 2")
        XCTAssertEqual(draft.properties.last?.key, "status-2")
        XCTAssertEqual(draft.properties.last?.options, ["To do", "In progress", "Done"])
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Grouped by Status 2, a new property")
    }

    func testAViewWhosePropertyIsGoneSaysWhatItNeeds() throws {
        var draft = try book(Self.saved)
        let views = edit(draft)
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Needs a Select or Status property")
        draft.properties.append(TypeProperty(name: "Shelf", key: "shelf", type: "select"))
        draft.properties.append(TypeProperty(name: "State", key: "state", type: "select"))
        XCTAssertEqual(views.detail(of: draft.views[1], in: draft), "Grouped by State", "the board's own group, not the first that fits")
    }

    func testAddingBackARemovedLayoutBringsThatViewBack() throws {
        var draft = try book(Self.saved)
        var views = edit(draft)
        let board = draft.views[1]
        views.remove("two", from: &draft)
        views.add(.board, to: &draft)
        XCTAssertEqual(draft.views.last, board, "same name, group and filters")
        XCTAssertNil(views.removed)
    }

    func testNamesStayUniqueAndNeverEmpty() throws {
        var draft = try book(Self.saved)
        var views = edit(draft)
        views.rename("one", to: "   ", in: &draft)
        XCTAssertEqual(draft.views[0].name, "Shelf")
        views.rename("one", to: "covers", in: &draft)
        XCTAssertEqual(draft.views[0].name, "covers 2")
        views.add(.grid, to: &draft)
        views.add(.grid, to: &draft)
        XCTAssertEqual(draft.views.suffix(2).map(\.name), ["Grid", "Grid 2"])
    }

    func testTheLastViewStays() throws {
        var draft = try book(Self.saved)
        var views = edit(draft)
        for id in ["one", "two", "three"] { views.remove(id, from: &draft) }
        XCTAssertEqual(draft.views.map(\.name), ["Covers"])
    }

    func testAnotherLayoutRenamesOnlyADefaultName() throws {
        var draft = try book(Self.saved)
        var views = edit(draft)
        views.setLayout("three", .table, in: &draft)
        XCTAssertEqual(draft.views[2].name, "Covers", "a name someone wrote stays")
        let grid = views.add(.grid, to: &draft)
        views.setLayout(grid, .calendar, in: &draft)
        XCTAssertEqual(draft.views.last?.name, "Calendar")
        XCTAssertEqual(draft.properties.map(\.name), ["Author", "Date"])
        views.setLayout(grid, .list, in: &draft)
        XCTAssertEqual(draft.views.last?.name, "List")
        XCTAssertEqual(draft.properties.map(\.name), ["Author"], "the date came with the calendar and leaves with it")
    }

    func testDraggingAViewIntoPlace() throws {
        var draft = try book(Self.saved)
        let views = edit(draft)
        views.move(fromOffsets: [0], toOffset: 3, in: &draft)
        XCTAssertEqual(draft.views.map(\.id), ["two", "three", "one"])
        views.move(fromOffsets: [2], toOffset: 0, in: &draft)
        XCTAssertEqual(draft.views.map(\.id), ["one", "two", "three"])
    }

    func testALayoutThisAppDoesNotOfferKeepsItsPlace() throws {
        let draft = try book("views:\n  - id: one\n    name: Titles\n    view: table\n    look: list\n")
        let views = edit(draft, layouts: [.table, .board, .calendar, .timeline, .grid])
        XCTAssertEqual(views.choices(for: draft.views[0]), [.list, .table, .board, .calendar, .timeline, .grid])
        XCTAssertFalse(views.missing(in: draft).contains(.list))
        XCTAssertEqual(views.detail(of: draft.views[0], in: draft), "A list on iPhone, a table on Mac")
    }
}
