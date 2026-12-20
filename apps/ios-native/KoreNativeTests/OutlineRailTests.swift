import XCTest
@testable import Kore_Native

/// The iPhone's outline rail lists what a reader sees, from one section (Tauri's rail).
final class OutlineRailTests: XCTestCase {
    func testHeadingsReadAsTheirWords() {
        let entries = OutlineRail.headings(in: "# Desktop UI references\n\n## [[Linear]]\ntext\n### [Raycast](https://raycast.com) **app**\n")
        XCTAssertEqual(entries.map(\.text), ["Linear", "Raycast app"])
        XCTAssertEqual(entries.map(\.level), [2, 3])
    }

    func testOneSectionIsEnough() {
        XCTAssertEqual(OutlineRail.headings(in: "Words first\n\n## Only section\nmore").count, 1)
    }
}
