import XCTest
@testable import Kore_Native

/// A view drawn small, and the values a note made in one starts with.
final class ViewGlanceTests: XCTestCase {
    private let properties = [
        SchemaProperty(name: "Status", key: "status", type: "status", options: ["Active", "Done"], target: nil),
        SchemaProperty(name: "Due", key: "due", type: "date", options: [], target: nil),
        SchemaProperty(name: "Owner", key: "owner", type: "person", options: [], target: nil),
        SchemaProperty(name: "Size", key: "size", type: "number", options: [], target: nil),
        SchemaProperty(name: "Areas", key: "areas", type: "multiselect", options: [], target: nil),
    ]
    private let today = TypeLens.dayFormat.date(from: "2027-03-10")!
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }()

    private func row(_ title: String, _ status: String, _ due: String? = nil) -> TypeRow {
        var values: [String: FrontmatterValue] = ["status": .string(status)]
        if let due { values["due"] = .string(due) }
        return TypeRow(note: NoteSummary(path: title + ".md", title: title, preview: "", modified: today, folder: ""), values: values)
    }

    private func glance(_ view: SavedView, _ rows: [TypeRow]) -> ViewGlance {
        ViewGlance(view, of: rows, properties: properties, today: today, calendar: calendar)
    }

    func testATableShowsItsFirstTitles() {
        let view = SavedView(id: "a", name: "Active", view: .table, sorts: [ViewSort(key: ViewSort.title, ascending: true)],
                             filters: [ViewFilter(key: "status", op: .is, text: "Active")])
        let glance = glance(view, [row("Borea", "Active"), row("Atlas", "Active"), row("Cedar", "Done")])
        XCTAssertEqual(glance.count, 2)
        guard case .lines(let lines) = glance.picture else { return XCTFail("not lines") }
        XCTAssertEqual(lines.map(\.title), ["Atlas", "Borea"])
        XCTAssertNotNil(lines.first?.color)
    }

    func testABoardShowsItsLanes() {
        let glance = glance(SavedView(id: "b", name: "", view: .board, group: "status"), [row("A", "Active"), row("B", "Active")])
        guard case .lanes(let lanes) = glance.picture else { return XCTFail("not lanes") }
        XCTAssertEqual(lanes.map(\.cards), [2, 0])
    }

    func testACalendarOpensOnTheWeeksThatHoldNotes() {
        let view = SavedView(id: "c", name: "", view: .calendar)
        guard case .days(let near) = glance(view, [row("A", "Active", "2027-03-08")]).picture else { return XCTFail("not days") }
        XCTAssertEqual(near.firstIndex(of: true), 0, "Monday of this week")
        guard case .days(let far) = glance(view, [row("A", "Active", "2027-06-02")]).picture else { return XCTFail("not days") }
        XCTAssertEqual(far.firstIndex(of: true), 2)
        XCTAssertEqual(far.count, 28)
    }

    func testATimelineFitsItsBars() {
        let glance = glance(SavedView(id: "d", name: "", view: .timeline), [row("A", "Active", "2027-03-01"), row("B", "Active", "2027-03-31")])
        guard case .bars(let bars) = glance.picture else { return XCTFail("not bars") }
        XCTAssertEqual(bars.first?.start, 0)
        XCTAssertTrue(bars.allSatisfy { $0.start + $0.width <= 1.0001 })
    }

    func testANewNoteStartsWithWhatTheFiltersAsk() {
        func start(_ filters: [ViewFilter], _ match: FilterMatch = .all) -> [String: FrontmatterValue] {
            TypeLens.starting(SavedView(id: "", name: "", view: .table, match: match, filters: filters), properties, today: today)
        }
        let status = ViewFilter(key: "status", op: .is, text: "Active"), done = ViewFilter(key: "status", op: .is, text: "Done")
        XCTAssertEqual(start([status, done]), ["status": .string("Active")])
        XCTAssertEqual(start([status, ViewFilter(key: "size", op: .is, text: "3")], .any), [:])
        XCTAssertEqual(start([ViewFilter(key: "size", op: .is, text: "3"), ViewFilter(key: "owner", op: .is, text: "Lina"),
                              ViewFilter(key: "areas", op: .is, text: "Home"), ViewFilter(key: "due", op: .notEmpty, text: "")]),
                       ["size": .number(3), "owner": .string("[[Lina]]"), "areas": .list(["Home"]), "due": .string("2027-03-10")])
        XCTAssertEqual(start([ViewFilter(key: "size", op: .gt, text: "3"), ViewFilter(key: "gone", op: .is, text: "x")]), [:])
    }
}
