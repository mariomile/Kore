import XCTest
@testable import Kore_Native

final class NoteTemplatesTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 9, hour: 14, minute: 5))!

    private var values: NoteTemplates.Values {
        NoteTemplates.Values(title: "Plan", date: "Tue, June 9th, 2026", dateIso: "2026-06-09", time: "14:05", now: now)
    }

    func testPlaceholders() {
        let out = NoteTemplates.expand("# {{title}}\n{{date}} {{ DATE:iso }} {{time}} {{date:YYYY/MM/DD}} {{time:hh:mm a}} {{other}}", values)
        XCTAssertEqual(out, "# Plan\nTue, June 9th, 2026 2026-06-09 14:05 2026/06/09 02:05 pm {{other}}")
    }

    func testDayLabelOrdinals() {
        let day = { (d: Int) in NoteTemplates.dayLabel(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: d))!) }
        XCTAssertEqual(day(9), "Tue, June 9th, 2026")
        XCTAssertTrue(day(1).hasSuffix("1st, 2026"))
        XCTAssertTrue(day(22).hasSuffix("22nd, 2026"))
        XCTAssertTrue(day(13).hasSuffix("13th, 2026"))
    }

    func testMergeCarriesPropertiesAndTags() {
        let template = "---\ntitle: Meeting\ntags:\n  - meeting\nrole:\nup: \"[[{{title}}]]\"\nattendees:\n  - Ada\n---\n## Agenda\n"
        let note = "---\nattendees:\n  - Grace\ntags:\n  - team\n---\nBody\n"
        let merged = NoteTemplates.merging(note, template: template, values: values)
        let found = NoteText.frontmatterValues(merged)
        XCTAssertEqual(found.first { $0.key == "attendees" }?.value, .list(["Grace", "Ada"]))
        XCTAssertEqual(found.first { $0.key == "tags" }?.value, .list(["team", "meeting"]))
        XCTAssertEqual(found.first { $0.key == "up" }?.value, .string("[[Plan]]"))
        XCTAssertNil(found.first { $0.key == "title" }, "a template's own name never travels")
        XCTAssertTrue(merged.hasSuffix("---\nBody\n"))
    }

    func testInsertingAtCaretWithoutFrontmatterChangesNothingAbove() {
        let template = "---\ntitle: Snippet\n---\nHello {{title}}\n"
        let (text, caret) = NoteTemplates.inserting(template, into: "# A\n\nB", at: 4, values: values)
        XCTAssertEqual(text, "# A\nHello Plan\n\nB")
        XCTAssertEqual(caret, 4 + "Hello Plan\n".count)
    }

    func testInsertingTemplateWithTagsMovesCaretPastNewFrontmatter() {
        let template = "---\ntags:\n  - person\n---\nBody\n"
        let (text, caret) = NoteTemplates.inserting(template, into: "# A\n", at: 4, values: values)
        XCTAssertTrue(text.hasPrefix("---\ntags:\n  - person\n---\n# A\nBody"))
        XCTAssertEqual((text as NSString).substring(to: caret).hasSuffix("Body\n"), true)
    }

    func testRemovingTag() {
        let note = "---\ntags:\n  - a\n  - b\n---\nText #b and #bb\n"
        XCTAssertEqual(NoteText.removingTag(note, tag: "b"), "---\ntags:\n  - a\n---\nText and #bb\n")
        XCTAssertEqual(NoteText.removingTag("---\ntags:\n  - a\n---\nx\n", tag: "a"), "x\n")
        XCTAssertNil(NoteText.removingTag("x\n", tag: "a"))
    }

    func testMonthPickTarget() {
        let calendar = Calendar.current
        let selected = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 6, day: 9))!
        XCTAssertEqual(MonthPicker.target(year: 2026, month: 3, selected: selected, today: today), selected)
        XCTAssertEqual(MonthPicker.target(year: 2026, month: 6, selected: selected, today: today), today)
        XCTAssertEqual(MonthPicker.target(year: 2025, month: 12, selected: selected, today: today), calendar.date(from: DateComponents(year: 2025, month: 12, day: 1)))
    }
}
