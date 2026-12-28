import XCTest
@testable import Kore_Native

/// A type page's views: the live one on this iPhone, saved ones written
/// back to the type's note on every change.
@MainActor
final class TypeViewStateTests: XCTestCase {
    private var defaults: UserDefaults!
    private var written: [[SavedView]] = []

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "TypeViewStateTests")
        defaults.removePersistentDomain(forName: "TypeViewStateTests")
        written = []
    }

    private func type() -> NoteType {
        let status = SchemaProperty(name: "Status", key: "status", type: "select", options: ["Planned", "Done"], target: nil)
        return NoteType(tag: "project", key: "project", icon: nil, folder: nil, summary: nil, properties: [status], path: "tags/project.md")
    }

    private func state(_ saved: [SavedView] = []) -> TypeViewState {
        TypeViewState(type: type(), saved: saved, defaults: defaults) { edit in
            var next = self.written.last ?? saved
            try edit(&next)
            self.written.append(next)
            return next
        }
    }

    func testLiveViewKeepsItsSortOnThisIPhoneAndWritesNothing() throws {
        let s = state()
        try s.change { $0.sorts = [ViewSort(key: "status", ascending: false)]; $0.view = .board }
        XCTAssertTrue(written.isEmpty, "a live view writes nothing to the note")
        let again = state()
        XCTAssertEqual(again.current.sorts, [ViewSort(key: "status", ascending: false)])
        XCTAssertEqual(again.current.view, .board)
        XCTAssertEqual(again.current.name, "Board")
    }

    func testFirstNewViewSavesTheLiveOneTooAndShowsTheNewOne() throws {
        let s = state()
        try s.change { $0.filters = [ViewFilter(key: "status", op: .is, text: "Done")] }
        try s.add(.board)
        XCTAssertEqual(s.saved.map(\.name), ["Table", "Board"])
        XCTAssertEqual(s.current.name, "Board")
        XCTAssertEqual(s.current.filters, [ViewFilter(key: "status", op: .is, text: "Done")], "a new view keeps the filters")
        XCTAssertEqual(written.last?.count, 2)
        try s.add(.board)
        XCTAssertEqual(s.saved.last?.name, "Board 2")
    }

    func testTheLiveViewStaysOnScreenOnceTheSettingsSaveItBehindAnother() throws {
        let s = state()
        TypeViewState.liveSaved(as: "table", of: "project")
        s.reload([SavedView(id: "board", name: "Board", view: .board), SavedView(id: "table", name: "All", view: .table)])
        XCTAssertEqual(s.current.id, "table")
        XCTAssertEqual(state(s.saved).current.id, "board", "opened afresh, the page shows the first")
    }

    func testAPageOpensOnTheFirstViewAndComesBackToTheOneItShowed() throws {
        let views = [SavedView(id: "a", name: "One", view: .table), SavedView(id: "b", name: "Two", view: .grid)]
        let page = state(views)
        XCTAssertEqual(page.current.id, "a")
        var kept: String?
        page.onShow = { kept = $0 }
        page.show("b")
        XCTAssertEqual(kept, "b", "for the pane to come back to")
        XCTAssertEqual(TypeViewState(type: type(), saved: views, opening: "b", defaults: defaults) { _ in views }.current.id, "b")
        page.open(on: nil)
        XCTAssertEqual(page.current.id, "a", "opened from the sidebar")
        XCTAssertEqual(state([]).current.id, SavedView.liveID)
    }

    func testAnotherOrderKeepsTheViewOnScreen() throws {
        let page = state([SavedView(id: "a", name: "One", view: .table), SavedView(id: "b", name: "Two", view: .grid), SavedView(id: "c", name: "Three", view: .board)])
        try page.move("c", to: 0)
        XCTAssertEqual(page.saved.map(\.id), ["c", "a", "b"])
        XCTAssertEqual(written.last?.map(\.id), ["c", "a", "b"], "in the type's note, so on every device")
        XCTAssertEqual(page.current.id, "a")
        try page.move(fromOffsets: [0], toOffset: 3)
        XCTAssertEqual(page.saved.map(\.id), ["a", "b", "c"], "a list's drag")
        try page.move("a", to: 9)
        XCTAssertEqual(written.count, 2, "no such place")
    }

    func testASavedViewKeepsItsOwnHiddenFieldsAndTheOthersThisDevices() throws {
        try state().setHidden(["owner"])
        XCTAssertTrue(written.isEmpty)
        let page = state([SavedView(id: "a", name: "One", view: .table), SavedView(id: "b", name: "Two", view: .grid)])
        XCTAssertEqual(page.hidden, ["owner"], "until it has its own")
        try page.setHidden([])
        XCTAssertEqual(page.hidden, [])
        XCTAssertEqual(written.last?.map(\.hidden), [[], nil])
        page.show("b")
        XCTAssertEqual(page.hidden, ["owner"])
    }

    func testChangingASavedViewWritesItBack() throws {
        let s = state([SavedView(id: "a", name: "Mine", view: .table)])
        try s.change { $0.tableGroup = "status" }
        XCTAssertEqual(written.last?.first?.tableGroup, "status")
        XCTAssertTrue(s.current.narrowed, "a table's grouping lights the options")
    }

    func testRenameAndDeleteKeepTheLastView() throws {
        let s = state([SavedView(id: "a", name: "One", view: .table), SavedView(id: "b", name: "Two", view: .grid)])
        s.show("b")
        try s.rename("b", to: "  Gallery ")
        XCTAssertEqual(s.current.name, "Gallery")
        try s.delete("b")
        XCTAssertEqual(s.current.id, "a", "deleting the view on screen shows the first left")
        try s.delete("a")
        XCTAssertEqual(s.saved.count, 1, "the last view stays")
    }

    func testAFailedWriteLeavesTheViewAsItWas() {
        let s = TypeViewState(type: type(), saved: [SavedView(id: "a", name: "One", view: .table)], defaults: defaults) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertThrowsError(try s.change { $0.sorts = [ViewSort(key: "$title", ascending: true)] })
        XCTAssertEqual(s.current.sorts, [])
    }
}
