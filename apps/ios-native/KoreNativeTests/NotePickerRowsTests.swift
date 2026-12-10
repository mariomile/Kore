import XCTest
@testable import Kore_Native

final class NotePickerRowsTests: XCTestCase {
    func testDetailNamesTypeAndFoldsDeepFolders() {
        XCTAssertNil(NotePickerRows.detail(path: "Journal.md", typeName: nil), "a root note with no type keeps one line")
        XCTAssertNil(NotePickerRows.detail(path: "notes/Idea.md", typeName: nil), "the plain notes folder is no crumb")
        XCTAssertEqual(NotePickerRows.detail(path: "People/Ada.md", typeName: "Person"), "Person · People")
        XCTAssertEqual(NotePickerRows.detail(path: "Journal.md", typeName: "Person"), "Person")
        XCTAssertEqual(NotePickerRows.detail(path: "A/B/C.md", typeName: nil), "A › B")
        XCTAssertEqual(NotePickerRows.detail(path: "Areas/Work/Clients/Acme/Kickoff.md", typeName: nil), "Areas › … › Clients › Acme")
    }

    func testURLFromQuery() {
        XCTAssertEqual(NotePickerRows.url(fromQuery: "example.com"), "https://example.com")
        XCTAssertEqual(NotePickerRows.url(fromQuery: "www.kore.app/docs"), "https://www.kore.app/docs")
        XCTAssertEqual(NotePickerRows.url(fromQuery: "https://a.io/x?y=1"), "https://a.io/x?y=1")
        XCTAssertNil(NotePickerRows.url(fromQuery: "beta"))
        XCTAssertNil(NotePickerRows.url(fromQuery: "see example.com"), "spaces mean a search")
        XCTAssertNil(NotePickerRows.url(fromQuery: "v1.2"), "a version is not a domain")
    }

    func testWikiLinkForSelection() {
        XCTAssertEqual(NotePickerRows.wikiLink(stem: "Ada Lovelace", title: "Ada Lovelace", text: "beta"), "[[Ada Lovelace|beta]]")
        XCTAssertEqual(NotePickerRows.wikiLink(stem: "Ada Lovelace", title: "Ada Lovelace", text: "ada lovelace"), "[[Ada Lovelace]]")
        XCTAssertEqual(NotePickerRows.wikiLink(stem: "Ada", title: "Ada", text: "a|b]"), "[[Ada|a b]]")
        XCTAssertEqual(NotePickerRows.webLink(url: "https://x.io", text: "go"), "[go](https://x.io)")
    }
}
