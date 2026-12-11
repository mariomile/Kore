import XCTest
@testable import Kore_Native

/// The board, calendar and timeline arrangements, against Kore's
/// collection-board, collection-calendar and timeline-layout rules.
final class TypeLayoutsTests: XCTestCase {
    private func row(_ title: String, _ values: [String: FrontmatterValue] = [:]) -> TypeRow {
        TypeRow(note: NoteSummary(path: "\(title).md", title: title, preview: "", modified: Date(), folder: ""), values: values)
    }

    private func prop(_ name: String, _ type: String, options: [String] = []) -> SchemaProperty {
        SchemaProperty(name: name, key: name.lowercased(), type: type, options: options, target: nil)
    }

    func testStatusLanesKeepDeclaredOptionsThenStraysThenNone() {
        let status = prop("Status", "status", options: ["Planned", "Doing", "Done"])
        let rows = [row("A", ["status": .string("Done")]), row("B", ["status": .string("Blocked")]),
                    row("C"), row("D", ["status": .list(["x"])])]
        let lanes = TypeBoardLayout.lanes(rows, by: status)
        XCTAssertEqual(lanes.map(\.label), ["Planned", "Doing", "Done", "Blocked", "No Status"])
        XCTAssertEqual(lanes.map { $0.rows.map(\.note.title) }, [[], [], ["A"], ["B"], ["C", "D"]])
        XCTAssertEqual(lanes[2].color, .blue, "Done takes its hashed option colour, as on the Mac")
        XCTAssertNil(lanes.last?.commit)
    }

    func testCheckboxLanesAndMultiselectCardInEveryLane() {
        let done = prop("Done", "checkbox")
        let lanes = TypeBoardLayout.lanes([row("A", ["done": .bool(true)]), row("B")], by: done)
        XCTAssertEqual(lanes.map(\.label), ["Done \u{2713}", "No Done"])
        XCTAssertEqual(lanes.map(\.commit), [.bool(true), .bool(false)])

        let tags = prop("Topics", "multiselect", options: ["ai"])
        let multi = TypeBoardLayout.lanes([row("A", ["topics": .list(["ai", "ux"])]), row("B")], by: tags)
        XCTAssertEqual(multi.map(\.label), ["ai", "ux", "No Topics"])
        XCTAssertEqual(multi.map { $0.rows.map(\.note.title) }, [["A"], ["A"], ["B"]])
    }

    func testRelationLanesSortedByShownName() {
        let owner = prop("Owner", "person")
        let lanes = TypeBoardLayout.lanes([row("A", ["owner": .string("[[Zed]]")]), row("B", ["owner": .string("[[ada|Ada]]")])], by: owner)
        XCTAssertEqual(lanes.map(\.label), ["Ada", "Zed", "No Owner"])
        XCTAssertEqual(lanes[0].commit, .string("[[ada|Ada]]"))
    }

    func testManualOrderComesFirst() {
        let status = prop("Status", "select", options: ["Doing"])
        let lanes = TypeBoardLayout.lanes([row("A", ["status": .string("Doing")]),
                                           row("B", ["status": .string("Doing"), "order": .number(2)]),
                                           row("C", ["status": .string("Doing"), "order": .number(1)])], by: status)
        XCTAssertEqual(lanes[0].rows.map(\.note.title), ["C", "B", "A"])
    }

    func testMoveWritesTheLaneValue() {
        let status = prop("Status", "status", options: ["Doing", "Done"])
        let card = row("A", ["status": .string("Doing")])
        let lanes = TypeBoardLayout.lanes([card], by: status)
        XCTAssertNil(TypeBoardLayout.move(card, from: lanes[0], to: lanes[0], property: status), "same lane: nothing")
        XCTAssertEqual(TypeBoardLayout.move(card, from: lanes[0], to: lanes[1], property: status), .some(.string("Done")))
        XCTAssertEqual(TypeBoardLayout.move(card, from: lanes[0], to: lanes[2], property: status), .some(nil), "No Status clears")

        let topics = prop("Topics", "multiselect")
        let multi = row("B", ["topics": .list(["ai", "ux"])])
        let mlanes = TypeBoardLayout.lanes([multi, row("C", ["topics": .list(["web"])])], by: topics)
        XCTAssertEqual(TypeBoardLayout.move(multi, from: mlanes[0], to: mlanes[2], property: topics), .some(.list(["ux", "web"])))
        XCTAssertEqual(TypeBoardLayout.starting(mlanes[2], property: topics), ["topics": .list(["web"])])
        XCTAssertEqual(TypeBoardLayout.starting(mlanes.last!, property: topics), [:])
    }

    func testCalendarPlacesOnlyPlainDays() {
        let due = prop("Due", "date")
        let placed = TypeCalendarLayout.byDay([row("A", ["due": .string("2026-12-20")]), row("B", ["due": .string("2026-12-20 10:00")]), row("C")], due)
        XCTAssertEqual(placed.days.keys.sorted(), ["2026-12-20"])
        XCTAssertEqual(placed.undated, 2)
        XCTAssertEqual(TypeCalendarLayout.undatedLine(1, field: "Due"), "1 note has no Due, so it shows in the table.")
        XCTAssertEqual(TypeCalendarLayout.undatedLine(2, field: "Due"), "2 notes have no Due, so they show in the table.")
    }

    func testCalendarGridIsWholeWeeksFromTheWeekStart() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let december = TypeLens.dayFormat.date(from: "2026-12-01")!
        let grid = TypeCalendarLayout.grid(month: december, calendar: calendar)
        XCTAssertEqual(grid.count % 7, 0)
        XCTAssertEqual(TypeLens.dayFormat.string(from: grid[0]), "2026-11-30", "December 2026 starts on a Tuesday")
        XCTAssertEqual(TypeLens.dayFormat.string(from: grid.last!), "2027-01-03")
    }

    func testTimelineFieldsBySchemaAndName() {
        let fields = TypeTimelineLayout.fields([prop("Due", "date"), prop("Kickoff", "date")])
        XCTAssertEqual(fields?.start.key, "kickoff")
        XCTAssertEqual(fields?.end?.key, "due")
        let single = TypeTimelineLayout.fields([prop("When", "date")])
        XCTAssertEqual(single?.start.key, "when")
        XCTAssertNil(single?.end)
        XCTAssertNil(TypeTimelineLayout.fields([prop("Status", "status")]))
        let next = TypeTimelineLayout.fields([prop("Opened", "date"), prop("Closed", "date")])
        XCTAssertEqual(next?.end?.key, "closed", "no names match: the next date after the start")
    }

    func testTimelineSpanAndWindow() {
        let fields = TypeTimelineLayout.Fields(start: prop("Start", "date"), end: prop("End", "date"))
        let span = TypeTimelineLayout.span(row("A", ["start": .string("2026-12-01"), "end": .string("2026-12-05")]), fields)
        XCTAssertEqual(span?.days, 5)
        let backwards = TypeTimelineLayout.span(row("B", ["start": .string("2026-12-05"), "end": .string("2026-12-01")]), fields)
        XCTAssertEqual(backwards?.days, 1, "an end before the start is a one-day bar")
        let endOnly = TypeTimelineLayout.span(row("C", ["end": .string("2026-12-09")]), fields)
        XCTAssertEqual(endOnly?.startText, "2026-12-09")
        XCTAssertNil(TypeTimelineLayout.span(row("D"), fields))

        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let today = TypeLens.dayFormat.date(from: "2026-12-11")!
        let window = TypeTimelineLayout.window([span!], zoom: .week, today: today, calendar: calendar)
        XCTAssertEqual(TypeLens.dayFormat.string(from: window.start), "2026-11-16", "14 days before Dec 1, back to Monday")
        XCTAssertEqual(window.days % 7, 0)
        let last = calendar.date(byAdding: .day, value: window.days - 1, to: window.start)!
        XCTAssertGreaterThanOrEqual(last, calendar.date(byAdding: .day, value: 14, to: today)!)
    }

    /// Last opened: the latest open first, then notes never opened, newest edit first.
    func testLastOpenedPutsRecentOpensFirstThenNewestEdits() {
        let day: (Double) -> Date = { Date(timeIntervalSince1970: $0 * 86_400) }
        let notes = [
            NoteSummary(path: "a.md", title: "A", preview: "", modified: day(5), folder: ""),
            NoteSummary(path: "b.md", title: "B", preview: "", modified: day(1), folder: ""),
            NoteSummary(path: "c.md", title: "C", preview: "", modified: day(9), folder: ""),
            NoteSummary(path: "d.md", title: "D", preview: "", modified: day(2), folder: ""),
        ]
        let opened = ["b.md": day(20), "d.md": day(30)]
        XCTAssertEqual(NoteListScreen.Sort.openedDesc.ordered(notes, opened: opened).map(\.path), ["d.md", "b.md", "c.md", "a.md"])
        XCTAssertEqual(NoteListScreen.Sort(.opened, ascending: true), .openedDesc)
    }
}
