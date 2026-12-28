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

    func testTheArrowsWalkCardsAndRows() {
        let list = [SlashCommand.page] + SlashCommand.found(SlashCommand.types(types), by: "project", at: 0, in: "")
        XCTAssertEqual(SlashCommand.parts(list), [.rows(0..<1), .cards(SlashType(types[1]), 1..<5), .rows(5..<6)])
        func step(_ step: SlashCommand.Step, _ place: Int) -> Int? { SlashCommand.step(step, from: place, in: list, columns: 3) }
        XCTAssertEqual(step(.down, 0), 1)
        XCTAssertEqual(step(.down, 1), 4)
        XCTAssertEqual(step(.down, 3), 4, "a shorter line's last card")
        XCTAssertEqual(step(.down, 4), 5)
        XCTAssertEqual(step(.down, 5), 0, "round to the top")
        XCTAssertEqual(step(.up, 4), 1)
        XCTAssertEqual(step(.right, 1), 2)
        XCTAssertEqual(step(.right, 4), 4)
        XCTAssertNil(step(.right, 5), "a row leaves the arrow to the text")
    }
}
