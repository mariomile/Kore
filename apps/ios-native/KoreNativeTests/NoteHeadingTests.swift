import XCTest
@testable import Kore_Native

/// The outline of both apps lists the headings a reader sees, and knows
/// which section is being read; a link to one and the path above a zoomed
/// block find those set in under an item too.
final class NoteHeadingTests: XCTestCase {
    private let note = "# Desktop UI references\n\n## [[Linear]]\n\n```\n## not a heading\n```\n### [Raycast](https://raycast.com) **app** ^abc12\n"

    func testHeadingsReadAsTheirWords() {
        let headings = NoteHeading.all(in: note)
        XCTAssertEqual(headings.map(\.text), ["Desktop UI references", "Linear", "Raycast app"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 3])
        XCTAssertEqual(headings[1].location, (note as NSString).range(of: "## [[Linear]]").location)
    }

    func testEachHeadingHasTheWordsUnderIt() {
        let text = "# Plan\n\nTwo words.\n\n## List\n- [ ] Call Ada - today\n\n---\n## Empty\n## Last\nIt's 3 o'clock"
        XCTAssertEqual(NoteHeading.words(under: NoteHeading.all(in: text), in: text), [2, 3, 0, 3])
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

    private let trip = """
    ---
    # not one: a property
    ---
    # Lisbon

    - ## Stops ^stops
      ### 1. Alfama

      > Go early

      ### 2. [[Belém]]
      Pastry

    ```
    ## code
    ```
    ## After #trip
    Words
    """

    func testEveryHeadingWhereverItStands() {
        let found = NoteHeading.all(in: trip)
        XCTAssertEqual(found.map(\.text), ["Lisbon", "Stops", "1. Alfama", "2. Belém", "After #trip"])
        XCTAssertEqual(found.map(\.level), [1, 2, 3, 3, 2])
    }

    func testALinkToAHeadingUnderAnItemShowsItsSectionAtTheMargin() {
        XCTAssertEqual(EmbedSyntax.transclusion(trip, heading: "1. alfama"), "### 1. Alfama\n\n> Go early")
        XCTAssertEqual(EmbedSyntax.transclusion(trip, heading: "Stops"),
                       "- ## Stops\n  ### 1. Alfama\n\n  > Go early\n\n  ### 2. [[Belém]]\n  Pastry")
        XCTAssertEqual(EmbedSyntax.transclusion(trip, heading: "After #trip"), "## After #trip\nWords")
        XCTAssertNil(EmbedSyntax.transclusion(trip, heading: "code"))
    }

    private func path(_ words: String, in text: String) -> [String] {
        let ns = text as NSString
        return BlockZoomPath.crumbs(in: ns, above: ns.lineRange(for: ns.range(of: words)).location, titleLine: ns.range(of: "# Note")).map(\.title)
    }

    func testThePathGoesThroughTitlesAndItemsAsTheyHold() {
        let text = "# Note\n\n## Plan\n- a\n  ### In a\n  words\n\n  - b\n    deep\n\n## Next\n- c\n  - ## d\n    e\nlast\n"
        XCTAssertEqual(path("words", in: text), ["Note", "Plan", "a", "In a"])
        XCTAssertEqual(path("deep", in: text), ["Note", "Plan", "a", "In a", "b"])
        XCTAssertEqual(path("### In a", in: text), ["Note", "Plan", "a"])
        XCTAssertEqual(path("    e", in: text), ["Note", "Next", "c", "d"])
        XCTAssertEqual(path("last", in: text), ["Note", "Next"])
        XCTAssertEqual(path("## Next", in: text), ["Note"])
    }
}
