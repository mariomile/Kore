import XCTest
@testable import Kore_Native

/// The outline of both apps lists the headings a reader sees, and knows
/// which section is being read.
final class NoteHeadingTests: XCTestCase {
    private let note = "# Desktop UI references\n\n## [[Linear]]\n\n```\n## not a heading\n```\n### [Raycast](https://raycast.com) **app** ^abc12\n"

    func testHeadingsReadAsTheirWords() {
        let headings = NoteHeading.all(in: note)
        XCTAssertEqual(headings.map(\.text), ["Desktop UI references", "Linear", "Raycast app"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 3])
        XCTAssertEqual(headings[1].location, (note as NSString).range(of: "## [[Linear]]").location)
    }

    func testTheTitleIsNoSection() {
        XCTAssertEqual(NoteHeading.sections(in: note).map(\.text), ["Linear", "Raycast app"])
        XCTAssertEqual(NoteHeading.sections(in: "---\ntags: a\n---\n\n# Title\n## Plan").map(\.text), ["Plan"])
        XCTAssertEqual(NoteHeading.sections(in: "Words first\n# Part one\n# Part two").map(\.text), ["Part one", "Part two"])
        XCTAssertEqual(NoteHeading.sections(in: "Words first\n\n## Only section\nmore").count, 1)
    }

    func testPropertiesTagsAndOtherSignsAreNoHeading() {
        let text = "---\n# a remark in the properties\ntags: a\n---\n#tag at the start\nsee #tag and # alone\n####### seven\n~~~\n# in code\n~~~\n## Real\n## "
        XCTAssertEqual(NoteHeading.all(in: text).map(\.name), ["Real", "Untitled heading"])
    }

    func testATabOrTheSpaceOptionTypesOpensAHeadingToo() {
        XCTAssertEqual(NoteHeading.all(in: "##\tPlan\r\n##\u{A0}Goals\n##\nwords").map(\.text), ["Plan", "Goals"])
    }

    func testALinkFindsItsHeadingByTheWordsAReaderSees() {
        let text = "---\n# plan\n---\n```\n# Plan\n```\n## [[Linear]] ^abc12\n## Plan\n## Plan"
        XCTAssertEqual(NoteHeading.named("plan", in: text)?.location, (text as NSString).range(of: "## Plan").location)
        XCTAssertEqual(NoteHeading.named("linear", in: text)?.text, "Linear")
        XCTAssertEqual(NoteHeading.named("**Plan**", in: text)?.text, "Plan")
        XCTAssertNil(NoteHeading.named("Goals", in: text))
    }

    func testTheSectionBeingReadIsTheLastHeadingAboveTheLine() {
        let headings = NoteHeading.all(in: "## A\none\n## B\ntwo\n## C\nthree")
        XCTAssertEqual(NoteHeading.reading(headings, at: 0), 0)
        XCTAssertEqual(NoteHeading.reading(headings, at: headings[1].location), 1)
        XCTAssertEqual(NoteHeading.reading(headings, at: headings[2].location - 1), 1)
        XCTAssertEqual(NoteHeading.reading(headings, at: 10_000), 2)
        XCTAssertEqual(NoteHeading.reading([], at: 5), 0)
    }
}
