import XCTest
@testable import Kore_Native

final class ReplyLinksTests: XCTestCase {
    private func markdown(_ text: String) -> String {
        ReplyLinks.markdown(text) { $0 == "2026-12-21" ? "Mon, Dec 21" : nil }
    }

    /// What the reader sees, and what each link opens.
    private func read(_ text: String) throws -> (words: String, opens: [String]) {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let drawn = try AttributedString(markdown: markdown(text), options: options)
        return (String(drawn.characters), drawn.runs.compactMap { $0.link.flatMap(ReplyLinks.target) })
    }

    func testADayInANotesTitleStaysPartOfItsLink() throws {
        for title in ["Bakery - one oven - impact 2026-12-21", "2026-12-21 Bakery", "2026-12-21-0930-one-oven"] {
            let reply = try read("Still open. [[\(title)]] and more")
            XCTAssertEqual(reply.words, "Still open. \(title) and more")
            XCTAssertEqual(reply.opens, [title])
        }
        XCTAssertEqual(markdown("[Oven 2026-12-21](Notes/Oven-2026-12-21.md)"), "[Oven 2026-12-21](Notes/Oven-2026-12-21.md)")
        XCTAssertEqual(markdown("https://example.com/?day=2026-12-21"), "https://example.com/?day=2026-12-21")
        XCTAssertEqual(markdown("`[[Oven]] 2026-12-21`"), "`[[Oven]] 2026-12-21`")
    }

    func testABareDayAndADaysLinkReadAsTheDateChip() throws {
        let reply = try read("Due 2026-12-21, see [[2026-12-21]] and [[2026-12-21|that day]].")
        XCTAssertEqual(reply.words, "Due Mon, Dec 21, see Mon, Dec 21 and that day.")
        XCTAssertEqual(reply.opens, ["2026-12-21", "2026-12-21", "2026-12-21"])
        XCTAssertEqual(markdown("Room 9999-99-99"), "Room 9999-99-99")
    }

    func testAnyTitleOpensItsNote() throws {
        for title in ["Oven: 2nd try (draft", "50% _done_ *now*", "Notes/Oven #2", "C# & Rust", "Perché no? è così"] {
            let reply = try read("[[\(title)]]")
            XCTAssertEqual(reply.words, title)
            XCTAssertEqual(reply.opens, [title])
        }
    }

    func testAPathWithSpacesIsALink() {
        XCTAssertEqual(markdown("[Oven](Notes/The oven 2026-12-21.md)"), "[Oven](<Notes/The oven 2026-12-21.md>)")
        XCTAssertEqual(markdown("[sic](see the note)"), "[sic](see the note)")
    }
}
