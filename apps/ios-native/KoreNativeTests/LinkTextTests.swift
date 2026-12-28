import XCTest
@testable import Kore_Native

final class LinkTextTests: XCTestCase {
    func testURLFromQuery() {
        XCTAssertEqual(LinkText.url(fromQuery: "example.com"), "https://example.com")
        XCTAssertEqual(LinkText.url(fromQuery: "www.kore.app/docs"), "https://www.kore.app/docs")
        XCTAssertEqual(LinkText.url(fromQuery: "https://a.io/x?y=1"), "https://a.io/x?y=1")
        XCTAssertNil(LinkText.url(fromQuery: "beta"))
        XCTAssertNil(LinkText.url(fromQuery: "see example.com"), "spaces mean a search")
        XCTAssertNil(LinkText.url(fromQuery: "v1.2"), "a version is not a domain")
    }

    func testWikiLinkForSelection() {
        XCTAssertEqual(LinkText.wikiLink(stem: "Ada Lovelace", text: "beta"), "[[Ada Lovelace|beta]]")
        XCTAssertEqual(LinkText.wikiLink(stem: "Ada Lovelace", text: "ada lovelace"), "[[Ada Lovelace]]")
        XCTAssertEqual(LinkText.wikiLink(stem: "Ada", text: "a|b]"), "[[Ada|a b]]")
        XCTAssertEqual(LinkText.wikiLink(stem: "ada-lovelace", text: "Ada Lovelace"), "[[ada-lovelace|Ada Lovelace]]", "a slug doesn't read as its title")
        XCTAssertEqual(LinkText.webLink(url: "https://x.io", text: "go"), "[go](https://x.io)")
    }
}
