import XCTest
@testable import Kore_Native

/// Unlinked mentions (core unlinked-mentions.ts + link-mention.ts): the Link
/// click edits exactly the occurrence the panel shows, and never one inside
/// a link, code or frontmatter.
final class UnlinkedMentionsTests: XCTestCase {
    func testLinkingKeepsTheProseSpellingAsTheAlias() {
        let note = "---\ntitle: Project Atlas\n---\nSee [[Project Atlas]] and `project atlas`.\nWe shipped project atlas today."
        XCTAssertEqual(UnlinkedMentions.linking("Project Atlas", in: note),
                       "---\ntitle: Project Atlas\n---\nSee [[Project Atlas]] and `project atlas`.\nWe shipped [[Project Atlas|project atlas]] today.")
    }

    func testNoLinkableOccurrenceMeansNothingToWrite() {
        XCTAssertNil(UnlinkedMentions.linking("Atlas", in: "Atlases and [Atlas](https://a.b) only"))
        XCTAssertNil(UnlinkedMentions.linking("A|B", in: "A|B here"), "link syntax in a title would not parse back")
    }

    func testTheSnippetMarksTheMatchedWords() {
        let note = "first\n  Met Project Atlas folks\nlast"
        let hit = try! XCTUnwrap(UnlinkedMentions.occurrence(of: "project atlas", in: note))
        let line = UnlinkedMentions.snippet(around: hit, in: note)
        XCTAssertEqual(line.text, "Met Project Atlas folks")
        XCTAssertEqual((line.text as NSString).substring(with: NSRange(location: line.match.lowerBound, length: line.match.count)), "Project Atlas")
    }
}
