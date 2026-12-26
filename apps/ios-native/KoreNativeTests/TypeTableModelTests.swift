import XCTest
@testable import Kore_Native

/// What a type's table and list show: columns, groups, words and the lines on screen.
final class TypeTableModelTests: XCTestCase {
    func testAValueReadsInWords() {
        XCTAssertEqual(TypeLens.words(.number(3), "rating"), "★★★☆☆")
        XCTAssertEqual(TypeLens.words(.number(9), "rating"), "9", "a rating past five stays a number")
        XCTAssertEqual(TypeLens.words(.list(["[[Ada|A. Lovelace]]", "[[Grace]]"]), "relations"), "A. Lovelace, Grace")
        XCTAssertEqual(TypeLens.words(.string("assets/plan.pdf"), "files"), "plan.pdf")
        XCTAssertEqual(TypeLens.words(nil, "text"), "")
        let updated = SchemaProperty(name: "Updated", key: "updated", type: "updated", options: [], target: nil)
        XCTAssertEqual(TypeLens.value(row("A", ["updated": .string("long ago")]), updated)?.text, TypeLens.dayFormat.string(from: Date(timeIntervalSince1970: 0)))
    }

    func testAColumnOfNumbersAddsUp() {
        let budget = SchemaProperty(name: "Budget", key: "budget", type: "number", options: [], target: nil)
        XCTAssertEqual(TypeTableModel.total([row("A", ["budget": .number(10)]), row("B", ["budget": .number(2.5)]), row("C")], budget), "\u{03A3} 12.5")
        XCTAssertNil(TypeTableModel.total([row("A")], budget))
        XCTAssertNil(TypeTableModel.total([row("A", ["due": .string("2026-01-08")])], due))
    }

    private let status = SchemaProperty(name: "Status", key: "status", type: "status", options: ["Planned", "In progress", "Done"], target: nil)
    private let due = SchemaProperty(name: "Due", key: "due", type: "date", options: [], target: nil)

    private func row(_ title: String, _ values: [String: FrontmatterValue] = [:]) -> TypeRow {
        TypeRow(note: NoteSummary(path: "\(title).md", title: title, preview: "", modified: Date(timeIntervalSince1970: 0), folder: ""), values: values)
    }

    private func day(_ text: String) -> Date { TypeLens.dayFormat.date(from: text)! }

    func testDaysReadInWords() {
        let today = day("2026-12-22")
        let expected = ["2026-12-22": "Today", "2026-12-23": "Tomorrow", "2026-12-21": "Yesterday", "2026-12-24": "Thu",
                        "2026-12-28": "Mon", "2026-12-29": "29 Dec", "2026-12-19": "19 Dec", "2027-01-08": "8 Jan",
                        "2027-09-01": "1 Sep 2027", "2025-03-04": "4 Mar 2025"]
        for (stored, words) in expected { XCTAssertEqual(DayWords.label(stored: stored, today: today), words, stored) }
        XCTAssertEqual(DayWords.label(stored: "next spring", today: today), "next spring")
        XCTAssertEqual(DayWords.label(stored: "2026-02-30", today: today), "2026-02-30", "no such day")
        XCTAssertEqual(DayWords.label(stored: "2026-12-23T09:30", today: today), "Tomorrow")
        XCTAssertEqual(CivilDay(stored: "2028-03-01")!.number - CivilDay(stored: "2028-02-28")!.number, 2, "a leap year")
    }

    func testOnlyAnOpenDeadlineIsLate() {
        XCTAssertTrue(TypeTableModel.isDeadline(due))
        for (name, key, late) in [("Data di scadenza", "data", true), ("When", "due_date", true), ("When", "dueDate", true), ("Kickoff", "kickoff", false), ("Residue", "residue", false)] {
            XCTAssertEqual(TypeTableModel.isDeadline(SchemaProperty(name: name, key: key, type: "date", options: [], target: nil)), late, name + " " + key)
        }
        XCTAssertTrue(TypeTableModel.finished(row("A", ["status": .string("Done")]), [status, due]))
        XCTAssertFalse(TypeTableModel.finished(row("B", ["status": .string("Planned")]), [status, due]))
    }

    func testTwoOptionsNeverStartWithTheSameColour() {
        XCTAssertEqual(OptionColor.hashed("Planned"), OptionColor.hashed("In progress"), "the pair that used to look alike")
        let shown = status.shownColors
        XCTAssertEqual(Set(shown.values).count, 3)
        XCTAssertEqual(shown["Planned"], "orange", "the first keeps its own hue")
        let picked = OptionColor.palette(["Planned", "Low"], colors: ["Low": "orange"])
        XCTAssertEqual(picked["Low"], .orange)
        XCTAssertNotEqual(picked["Planned"], .orange, "a picked colour is never shared")
    }

    func testGroupingLeavesItsColumnOutAndFoldsAGroup() {
        let lens = SavedView(id: "v", name: "Table", view: .table, tableGroup: "status")
        XCTAssertEqual(TypeTableModel.columns([status, due], hidden: [], lens: lens).map(\.key), ["due"])
        let rows = [row("A", ["status": .string("Done")]), row("B", ["status": .string("Planned")]), row("C")]
        let lines = TypeTableModel.lines(rows, lens: lens, properties: [status, due], folded: ["Done"])
        XCTAssertEqual(lines.map { line -> String in
            switch line {
            case .group(let lane, let folded): lane.label + (folded ? " folded" : "")
            case .note(let row): row.note.title
            }
        }, ["Planned", "B", "Done folded", "No Status", "C"])
    }

    func testAChoiceSortsByItsPlaceAmongTheOptions() {
        let rows = [row("done", ["status": .string("Done")]), row("stray", ["status": .string("Blocked")]), row("none"), row("planned", ["status": .string("Planned")])]
        let sorted = TypeLens.sort(rows, [ViewSort(key: "status", ascending: true)], properties: [status])
        XCTAssertEqual(sorted.map(\.note.title), ["planned", "done", "stray", "none"])
        XCTAssertEqual(TypeLens.sortWords("status").ascending, "First to last")
    }

    /// An app without lists drops a view whose layout it cannot read, so a
    /// list is written as a table with a look.
    func testAListIsSavedAsATableWithALook() {
        let list = SavedView(id: "a", name: "Reading", view: .list)
        let text = TypeViews.written([list], over: "---\nkore: tag\n---\n")
        XCTAssertTrue(text.contains("view: table\n    look: list"), text)
        XCTAssertEqual(TypeViews.parse(TypeYAML.parse(NoteText.splitFrontmatter(text).0 ?? "")["views"]), [list])
    }

    func testOnlyTheLinesOnScreenAreDrawn() {
        let window = LineWindow(heights: [50, 50, 80, 50])
        XCTAssertEqual(window.height, 230)
        XCTAssertEqual(window.lines(from: 0, to: 50), 0..<1)
        XCTAssertEqual(window.lines(from: 60, to: 101), 1..<3)
        XCTAssertEqual(window.lines(from: -100, to: 1000), 0..<4)
        XCTAssertEqual(window.lines(from: 400, to: 900), 4..<4)
        XCTAssertEqual(LineWindow(heights: []).lines(from: 0, to: 10), 0..<0)
    }

    func testAListRowPutsTheDayBesideTheTitleAndProseUnderIt() {
        let properties = [
            SchemaProperty(name: "Status", key: "status", type: "status", options: ["Todo"], target: nil),
            SchemaProperty(name: "Due", key: "due", type: "date", options: [], target: nil),
            SchemaProperty(name: "Role", key: "role", type: "text", options: [], target: nil),
            SchemaProperty(name: "About", key: "about", type: "text", options: [], target: nil),
            SchemaProperty(name: "Done", key: "done", type: "checkbox", options: [], target: nil),
        ]
        let note = NoteSummary(path: "a.md", title: "A", preview: "", modified: .distantPast, folder: "")
        let row = TypeRow(note: note, values: [
            "status": .string("Todo"), "due": .string("2026-01-08"), "role": .string("Mentor"),
            "about": .string("A long line that says what this note is for, in a sentence of its own."), "done": .bool(false),
        ])
        let parts = TypeTableModel.listParts(row, properties)
        XCTAssertEqual(parts.day?.key, "due")
        XCTAssertEqual(parts.prose?.key, "about")
        XCTAssertEqual(parts.rest.map(\.key), ["status", "role"], "an unticked box and empty fields stay out")
    }

    func testAnEmptyViewSaysWhatLeftNothing() {
        XCTAssertEqual(TypeLens.noMatch(in: "Books", query: " winter "), "Nothing in Books has “winter” in it.")
        XCTAssertEqual(TypeLens.noMatch(in: "Books", query: " "), "Nothing in Books fits this view’s filters.")
    }
}
