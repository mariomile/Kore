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
            ToolActivity(tool: "read_notes", summary: "", paths: ["Map.md", "Plan.md"]),
            ToolActivity(tool: "read_notes", summary: "", paths: ["Map.md"]),
            ToolActivity(tool: "read_notes", summary: "", paths: ["Broken.md"], failed: true),
            ToolActivity(tool: "edit_note", summary: "", paths: ["Changed.md"]),
        ]))
        XCTAssertEqual(notes.map(\.path), ["Plan.md", "Shops.md", "daily/2026-12-27.md", "Map.md"])
        XCTAssertEqual(notes.map(\.read), [true, false, true, true])
        XCTAssertEqual(AnswerNote.all(in: answer([])), [])
    }

    func testAPrivateNoteIsWithheldOnlyFromACloudModelThatDidNotReadIt() {
        var answer = self.answer(attached: ["Journal.md"], [])
        let note = AnswerNote.all(in: answer)[0]
        XCTAssertTrue(note.isWithheld(from: answer, isPrivate: true))
        XCTAssertFalse(note.isWithheld(from: answer, isPrivate: false))
        answer.onDevice = true
        XCTAssertFalse(note.isWithheld(from: answer, isPrivate: true))
        // Read first, made private since.
        XCTAssertFalse(AnswerNote(path: "Journal.md", read: true).isWithheld(from: self.answer([]), isPrivate: true))
    }

    func testARowKnowsItsFirstCardAndWhereItGoesOn() {
        // Five cards of 164 with 12 between them, on a page 370 wide.
        let start = CardRowPlace(offset: 0, room: 370, content: 868, step: 176)
        XCTAssertEqual([start.first, start.fitting], [0, 2])
        XCTAssertEqual([start.before, start.after], [false, true])
        let end = CardRowPlace(offset: 498, room: 370, content: 868, step: 176)
        XCTAssertEqual(end.first, 3)
        XCTAssertEqual([end.before, end.after], [true, false])
        let short = CardRowPlace(offset: 0, room: 370, content: 340, step: 176)
        XCTAssertEqual([short.before, short.after], [false, false])
    }
}
