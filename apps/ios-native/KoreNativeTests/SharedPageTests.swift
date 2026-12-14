import XCTest
@testable import Kore_Native

final class SharedPageTests: XCTestCase {
    private func item(_ results: [String: Any]) -> NSDictionary {
        [NSExtensionJavaScriptPreprocessingResultsKey: results] as NSDictionary
    }

    func testReadsTitleSelectionAndDescription() throws {
        let page = try XCTUnwrap(SharedPage.parse(item([
            "url": "https://example.com/a", "title": " A page ", "selection": "chosen words", "description": "About it",
        ])))
        XCTAssertEqual(page.url.absoluteString, "https://example.com/a")
        XCTAssertEqual(page.title, "A page")
        XCTAssertEqual(page.selection, "chosen words")
        XCTAssertEqual(page.description, "About it")
        XCTAssertEqual(page.quotable, "chosen words")
    }

    func testMissingDescriptionAndSelectionAreEmpty() throws {
        let page = try XCTUnwrap(SharedPage.parse(item(["url": "https://example.com", "title": "T", "selection": ""])))
        XCTAssertEqual(page.description, "")
        XCTAssertNil(page.quotable)
    }

    func testDescriptionIsQuotedWhenNothingSelected() throws {
        let page = try XCTUnwrap(SharedPage.parse(item(["url": "https://example.com", "description": "About it"])))
        XCTAssertEqual(page.quotable, "About it")
    }

    func testNonWebOrMalformedItemsFallBack() {
        XCTAssertNil(SharedPage.parse(item(["url": "mailto:a@b.c"])))
        XCTAssertNil(SharedPage.parse(item(["title": "no url"])))
        XCTAssertNil(SharedPage.parse(nil))
        XCTAssertNil(SharedPage.parse(["url": "https://example.com"] as NSDictionary))
    }
}
