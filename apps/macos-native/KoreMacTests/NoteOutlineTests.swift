import XCTest
@testable import Kore_Native

/// The outline rail reads the headings a reader sees (Tauri's rail): every
/// one of them, link syntax gone, and knows which section is being read.
final class NoteOutlineTests: XCTestCase {
    func testHeadingsReadAsTheirWordsAndFencesAreSkipped() {
        let text = "# Desktop UI references\n\n## [[Linear]]\n\n```\n## not a heading\n```\n### [Raycast](https://raycast.com) **app** ^abc12\n"
        let headings = NoteOutline.headings(text)
        XCTAssertEqual(headings.map(\.title), ["Desktop UI references", "Linear", "Raycast app"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 3])
        XCTAssertEqual(headings[1].offset, (text as NSString).range(of: "## [[Linear]]").location)
    }

    func testOneSectionIsEnoughForTheRail() {
        XCTAssertEqual(NoteOutline.headings("Some words\n\n## Only section\nmore").count, 1)
    }

    func testTheCurrentSectionIsTheLastHeadingAboveTheReadingLine() {
        let headings = NoteOutline.headings("## A\none\n## B\ntwo\n## C\nthree")
        XCTAssertEqual(NoteOutline.current(in: headings, reading: 0), 0)
        XCTAssertEqual(NoteOutline.current(in: headings, reading: headings[1].offset), 1)
        XCTAssertEqual(NoteOutline.current(in: headings, reading: headings[2].offset - 1), 1)
        XCTAssertEqual(NoteOutline.current(in: headings, reading: 10_000), 2)
        XCTAssertEqual(NoteOutline.current(in: [], reading: 5), 0)
    }
}
