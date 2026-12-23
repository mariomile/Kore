import XCTest
@testable import Kore_Native

/// A reply's note cards and pictures, and the ones that stay words.
final class ReplyEmbedTests: XCTestCase {
    private func sources(_ line: String) -> [String]? {
        if case .pictures(let pictures)? = ReplyEmbed.read(line) { pictures.map(\.source) } else { nil }
    }

    func testALineOfItsOwnIsACardOrAPicture() {
        XCTAssertEqual(ReplyEmbed.read(#"::note{path="Projects/Project Atlas.md"}"#), .note("Projects/Project Atlas.md"))
        XCTAssertEqual(sources("![[atlas.png|300]]"), ["atlas.png"])
        XCTAssertEqual(sources("![The map](assets/a%20map.jpg) ![[b.png]]"), ["assets/a%20map.jpg", "b.png"])
    }

    func testOtherLinesStayWords() {
        for line in [#"::note{path="../secret.md"}"#, #"::note{path="/etc/x.md"}"#, #"::note{path="a.txt"}"#, #"See ::note{path="a.md"}"#,
                     "See ![[atlas.png]]", "![[Project Atlas]]", "![Map](https://example.com/map.png)", "Words"] {
            XCTAssertNil(ReplyEmbed.read(line), line)
        }
    }

    func testAnEmbedStillArrivingIsHeldBack() {
        for line in ["::", "::no", "::note{", #"::note{path="Projects/Pro"#, "![", "![[atlas.p", "![[atlas.png]", "![The map", "![The map]", "![The map](assets/a"] {
            XCTAssertEqual(ReplyEmbed.settled(line), "", line)
        }
        XCTAssertEqual(ReplyEmbed.settled("Here it is: ![[atl"), "Here it is: ")
        XCTAssertEqual(ReplyEmbed.settled("One ![a](a.png) and ![b](b"), "One ![a](a.png) and ")
        XCTAssertEqual(ReplyEmbed.settled("See [![Logo](https://exa"), "See ")
        for line in [#"::note{path="a.md"}"#, "![[atlas.png]]", "![Map](a.png)", "Words", "", "Wow! [a", "Write `![` first", "::other", "![a] b"] {
            XCTAssertEqual(ReplyEmbed.settled(line), line)
        }
    }

    func testAPictureOnTheWebIsALinkToIt() {
        XCTAssertEqual(ReplyEmbed.words("See ![The map|300](https://example.com/map.png?a=1)."), "See [The map](<https://example.com/map.png?a=1>).")
        XCTAssertEqual(ReplyEmbed.words("![](https://example.com/map.png)"), "[example.com](<https://example.com/map.png>)")
        XCTAssertEqual(ReplyEmbed.words("[![Logo](https://example.com/a.png)](https://example.com)"), "[Logo](https://example.com)")
    }

    func testAnEmbedInsideASentenceReadsAsWords() {
        XCTAssertEqual(ReplyEmbed.words("In ![[assets/atlas.png|300]] and ![[Project Atlas]]"), "In atlas.png and [[Project Atlas]]")
        XCTAssertEqual(ReplyEmbed.words("Wow! [[Atlas]]"), "Wow! [[Atlas]]")
        XCTAssertEqual(ReplyEmbed.words("Type `![[a.png]]` for ![[a.png]]"), "Type `![[a.png]]` for a.png")
    }
}
