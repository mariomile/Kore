import XCTest
@testable import Kore_Native

/// The types and their views in the slash menu.
final class SlashViewsTests: XCTestCase {
    private func type(_ tag: String, views: [SavedView] = []) -> NoteType {
        var type = NoteType(tag: tag, key: tag, icon: nil, folder: nil, summary: nil, properties: [], path: "tags/\(tag).md")
        type.views = views
        return type
    }

    private var types: [NoteType] {
        [type("person"), type("project", views: [
            SavedView(id: "a", name: "Active", view: .list),
            SavedView(id: "b", name: "By status", view: .board),
            SavedView(id: "c", name: "Due", view: .calendar),
        ])]
    }

    private func titles(_ query: String) -> [String] {
        let all = SlashCommand.allCases + SlashCommand.types(types) + [.template("p.md", "Project")]
        return SlashCommand.found(all, by: query, at: 0, in: "").map { "\($0.title)" }
    }

    func testATypeOffersItsViewsAndANewOne() {
        XCTAssertEqual(titles("project"), ["All notes", "Active", "By status", "Due", "New view of Project", "Project"])
        XCTAssertEqual(titles("person"), ["All notes", "New view of Person"])
        XCTAssertEqual(titles("p").first, "Page", "the blocks stay first")
    }

    func testAViewIsFoundByItsNameAndATypeByTheWord() {
        XCTAssertEqual(titles("active"), ["Active"])
        XCTAssertEqual(titles("view"), ["Person", "Project"])
        XCTAssertFalse(titles("").contains("Active"))
        XCTAssertTrue(titles("").contains("Project"), "its type is there from the start")
        XCTAssertFalse(titles("new").contains("New view of Project"))
        XCTAssertEqual(SlashType(type("type/live-set")).query, "live")
        for name in [String(repeating: "a", count: 40), "हिन्दी नोट"] {
            let query = SlashType(type(name)).query, line = "/" + query
            XCTAssertNotNil(SlashCommand.query(in: line as NSString, caret: (line as NSString).length), "the menu stays open on \(query)")
        }
    }

    func testAPickWritesTheBlockOfTheView() {
        let found = SlashCommand.found(SlashCommand.types(types), by: "active", at: 0, in: "")
        guard case .block(let block)? = found.first?.pick(today: "", now: "") else { return XCTFail("no block") }
        XCTAssertEqual(block.text, "```collection\ntag: project\nsaved: a\n```")
    }

    func testTheBareSlashShowsEveryGroupInItsPlace() {
        let all = [.template("p.md", "Invoice")] + SlashCommand.types(types) + SlashCommand.allCases
        let sections = SlashCommand.sections(SlashCommand.found(all, by: "", at: 0, in: ""))
        XCTAssertEqual(sections.map(\.group.title), ["Text", "Lists and tables", "Links and dates", "Media", "Types", "Templates", "Callouts"])
        XCTAssertEqual(sections.map(\.range.lowerBound).dropFirst(), sections.map(\.range.upperBound).dropLast())
        XCTAssertEqual(sections.last?.range.count, EditorSyntax.calloutKinds.count)
    }

    func testAGroupIsFoundByItsNameTypedWhole() {
        XCTAssertEqual(titles("lists"), ["To-do", "Bullet list", "Numbered list", "Table"])
        XCTAssertEqual(titles("templates"), ["Project"])
        XCTAssertFalse(titles("link").contains("Today's date"), "a part of the name finds what is called so")
    }

    func testATypesViewsStandUnderItsName() {
        let found = SlashCommand.found(SlashCommand.types(types), by: "p", at: 0, in: "")
        XCTAssertEqual(SlashCommand.sections(found).map(\.group), [.views(SlashType(types[0])), .views(SlashType(types[1]))])
    }

    func testTheArrowsWalkTheRowsAndOptionTheGroups() {
        let list = SlashCommand.found([.heading1, .heading2, .todo, .table, .date], by: "", at: 0, in: "")
        func step(_ step: SlashCommand.Step, _ place: Int) -> Int { SlashCommand.step(step, from: place, in: list) }
        XCTAssertEqual((0..<5).map { step(.down, $0) }, [1, 2, 3, 4, 0], "round to the top")
        XCTAssertEqual(step(.up, 0), 4)
        XCTAssertEqual([0, 1, 2, 3, 4].map { step(.groupDown, $0) }, [2, 2, 4, 4, 0])
        XCTAssertEqual([0, 1, 2, 3, 4].map { step(.groupUp, $0) }, [4, 4, 0, 0, 2])
        XCTAssertEqual(SlashCommand.step(.down, from: 0, in: []), 0)
    }
}
