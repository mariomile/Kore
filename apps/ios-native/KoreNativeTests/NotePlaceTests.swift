import XCTest
@testable import Kore_Native

final class NotePlaceTests: XCTestCase {
    func testDetailNamesTypeAndFoldsDeepFolders() {
        XCTAssertNil(NotePlace.detail(path: "Journal.md", typeName: nil), "a root note with no type keeps one line")
        XCTAssertNil(NotePlace.detail(path: "notes/Idea.md", typeName: nil), "the plain notes folder is no crumb")
        XCTAssertEqual(NotePlace.detail(path: "People/Ada.md", typeName: "Person"), "Person · People")
        XCTAssertEqual(NotePlace.detail(path: "Journal.md", typeName: "Person"), "Person")
        XCTAssertEqual(NotePlace.detail(path: "A/B/C.md", typeName: nil), "A › B")
        XCTAssertEqual(NotePlace.detail(path: "Areas/Work/Clients/Acme/Kickoff.md", typeName: nil), "Areas › … › Clients › Acme")
    }

    func testLineNamesFolderThenType() {
        XCTAssertNil(NotePlace.line(path: "Journal.md", typeName: nil), "a root note with no type keeps one line")
        XCTAssertEqual(NotePlace.line(path: "Active/Project Atlas.md", typeName: "Project"), "Active · Project")
        XCTAssertEqual(NotePlace.line(path: "Journal.md", typeName: "Person"), "Person")
        XCTAssertEqual(NotePlace.line(path: "Areas/Work/Clients/Acme/Kickoff.md", typeName: "Meeting"), "Areas › … › Clients › Acme · Meeting")
    }
}
