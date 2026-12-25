import XCTest
@testable import Kore_Native

/// The five tags most notes start with keep a colour each; the rest are grey.
final class GraphColorsTests: XCTestCase {
    func testTheFiveMostUsedFirstTagsKeepOneColourEach() {
        var tags: [String: [String]] = ["plain.md": []]
        for (tag, count) in [("project", 7), ("meeting", 6), ("person", 5), ("book", 4), ("recipe", 3), ("idea", 2)] {
            for number in 0..<count { tags["\(tag)-\(number).md"] = [tag, "idea"] }
        }
        let colors = GraphColors(noteTags: tags)
        XCTAssertEqual(colors.entries.map(\.tag), ["project", "meeting", "person", "book", "recipe"])
        XCTAssertEqual(colors.entries.map(\.color), [.red, .amber, .blue, .green, .pink])
        XCTAssertNil(colors.option("idea"), "a sixth tag is grey")
        XCTAssertNil(colors.option(nil), "a note with no tag is grey")
    }

    func testTagsUsedAsOftenAreOrderedByName() {
        let colors = GraphColors(noteTags: ["a.md": ["work"], "b.md": ["art"]])
        XCTAssertEqual(colors.entries.map(\.tag), ["art", "work"])
    }
}
