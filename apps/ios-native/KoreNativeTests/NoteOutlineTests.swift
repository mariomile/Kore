import XCTest
@testable import Kore_Native

/// The outline lists what a reader sees, from one section (as Tauri).
final class NoteOutlineTests: XCTestCase {
    func testHeadingsReadAsTheirWords() {
        let entries = NoteOutline.headings(in: "# Desktop UI references\n\n## [[Linear]]\ntext\n### [Raycast](https://raycast.com) **app**\n")
        XCTAssertEqual(entries.map(\.text), ["Linear", "Raycast app"])
        XCTAssertEqual(entries.map(\.level), [2, 3])
    }

    func testOneSectionIsEnough() {
        XCTAssertEqual(NoteOutline.headings(in: "Words first\n\n## Only section\nmore").count, 1)
    }
}
