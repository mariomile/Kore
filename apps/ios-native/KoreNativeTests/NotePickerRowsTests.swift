import XCTest
@testable import Kore_Native

final class NotePickerRowsTests: XCTestCase {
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
