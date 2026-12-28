import XCTest
@testable import Kore_Native

/// The headings of a note, set in under an item or not, and what reads them:
/// a link to a heading and the path above a zoomed block.
final class NoteHeadingsTests: XCTestCase {
    private let note = """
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
    """ as NSString

    func testEveryHeadingWhereverItStands() {
        let found = NoteHeadings.all(in: note)
        XCTAssertEqual(found.map { NoteHeadings.words(of: $0, in: note) }, ["Lisbon", "Stops", "1. Alfama", "2. Belém", "After #trip"])
        XCTAssertEqual(found.map(\.level), [1, 2, 3, 3, 2])
    }

    func testALinkToAHeadingUnderAnItemShowsItsSectionAtTheMargin() {
        XCTAssertEqual(EmbedSyntax.transclusion(note as String, heading: "1. alfama"), "### 1. Alfama\n\n> Go early")
        XCTAssertEqual(EmbedSyntax.transclusion(note as String, heading: "Stops"),
                       "- ## Stops\n  ### 1. Alfama\n\n  > Go early\n\n  ### 2. [[Belém]]\n  Pastry")
        XCTAssertEqual(EmbedSyntax.transclusion(note as String, heading: "After #trip"), "## After #trip\nWords")
        XCTAssertNil(EmbedSyntax.transclusion(note as String, heading: "code"))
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
