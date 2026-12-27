import XCTest
@testable import Kore_Native

/// A chat's source rows keep a path with brackets whole.
final class ContextSourcesTests: XCTestCase {
    func testASourcePathKeepsItsBrackets() {
        XCTAssertEqual(ContextSources.paths(in: "Q\n\n(Attached notes: [[Plan (2026)]] (path: Work/Plan (2026).md), [[Ada (x)]] (path: Ada (x).md))"),
                       ["Work/Plan (2026).md", "Ada (x).md"])
    }
}
