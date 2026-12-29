import XCTest
@testable import Kore_Native

final class AnswerNoteTests: XCTestCase {
    private func answer(attached: [String]? = nil, _ steps: [ToolActivity]) -> ChatMessage {
        ChatMessage(role: .assistant, text: "Done.", activity: steps, sources: attached)
    }

    func testAttachedNotesComeFirstThenTheOnesItReadOnceEach() {
        let notes = AnswerNote.all(in: answer(attached: ["Plan.md", "Shops.md"], [
            ToolActivity(tool: "search_notes", summary: "", paths: ["Only found.md"]),
            ToolActivity(tool: "list_daily_notes", summary: "", paths: ["daily/2026-12-27.md"]),
            ToolActivity(tool: "read_notes", summary: "", paths: ["Map.md", "Plan.md", "assets/map.png"]),
            ToolActivity(tool: "read_notes", summary: "", paths: ["Map.md"]),
            ToolActivity(tool: "read_notes", summary: "", paths: ["Broken.md"], failed: true),
            ToolActivity(tool: "edit_note", summary: "", paths: ["Changed.md"]),
        ]))
        XCTAssertEqual(notes.map(\.path), ["Plan.md", "Shops.md", "daily/2026-12-27.md", "Map.md"])
        XCTAssertEqual(notes.map(\.read), [true, false, true, true])
        XCTAssertEqual(AnswerNote.all(in: answer([])), [])
    }

    func testAPrivateNoteIsWithheldOnlyFromACloudModelThatDidNotReadIt() {
        let attached = AnswerNote.all(in: answer(attached: ["Journal.md"], []))[0]
        XCTAssertTrue(attached.isWithheld(onDevice: false, isPrivate: true))
        XCTAssertFalse(attached.isWithheld(onDevice: false, isPrivate: false))
        XCTAssertFalse(attached.isWithheld(onDevice: true, isPrivate: true))
        // Read first, made private since.
        XCTAssertFalse(AnswerNote(path: "Journal.md", read: true).isWithheld(onDevice: false, isPrivate: true))
    }

    func testARowKnowsItsFirstCardAndWhereItGoesOn() {
        let row = ["a", "b", "c", "d", "e"]
        let start = CardRowPlace(row, visible: ["b", "a"])
        XCTAssertEqual([start.first, start.fitting], [0, 2])
        XCTAssertEqual([start.before, start.after], [false, true])
        let end = CardRowPlace(row, visible: ["c", "d", "e"])
        XCTAssertEqual([end.first, end.fitting], [2, 3])
        XCTAssertEqual([end.before, end.after], [true, false], "nothing after the last card")
        let whole = CardRowPlace(row, visible: row)
        XCTAssertEqual([whole.before, whole.after], [false, false])
        let unknown = CardRowPlace(row, visible: [])
        XCTAssertEqual([unknown.first, unknown.fitting], [0, 1])
        XCTAssertEqual([unknown.before, unknown.after], [false, false])
    }
}
