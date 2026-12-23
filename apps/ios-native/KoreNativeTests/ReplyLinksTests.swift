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
        for title in ["Bakery - one oven - impact 2026-12-21", "2026-12-21 Bakery"] {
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

    func testANoteReadsAsItsTitleAndNotItsFileName() throws {
        let titles = ["2026-12-21-0930-one-oven": "One oven for two shops", "Notes/plan.md": "The plan"]
        func words(_ text: String) -> String { ReplyLinks.markdown(text, dayLabel: { _ in nil }) { titles[$0] } }
        XCTAssertEqual(words("[[2026-12-21-0930-one-oven]]"), "[One oven for two shops](kore-note://2026-12-21-0930-one-oven)")
        XCTAssertEqual(words("[[2026-12-20-1010-costs-and-mills]]"), "[Costs and mills](kore-note://2026-12-20-1010-costs-and-mills)", "no such note: the name, readable")
        XCTAssertEqual(words("[plan.md](Notes/plan.md) [our plan](Notes/plan.md)"), "[The plan](Notes/plan.md) [our plan](Notes/plan.md)")
        XCTAssertEqual(words("[[2026-12-21-0930-one-oven|the oven]]"), "[the oven](kore-note://2026-12-21-0930-one-oven)")
    }

    private func sources(_ text: String) -> [String] {
        let read = ReplySources(text, isDay: { $0 == "2026-12-21" }, path: { ["A": "Notes/A.md", "Notes/A.md": "Notes/A.md"][$0] })
        return [read.text] + read.notes.map(\.target)
    }

    func testNotesAfterTheWordsAreTheirSources() {
        XCTAssertEqual(sources("Still open. [[One oven]] [[Two shops]]"), ["Still open.", "One oven", "Two shops"])
        XCTAssertEqual(sources("Still open. [[One oven]], [Two](Notes/Two shops.md)."), ["Still open.", "One oven", "Notes/Two shops.md"])
        XCTAssertEqual(sources("Still open ([[One oven]])."), ["Still open.", "One oven"])
        XCTAssertEqual(sources("**Mill** — [[One oven]]"), ["**Mill**", "One oven"])
        XCTAssertEqual(sources("Two prices left [[One oven]] [[Two shops]]."), ["Two prices left.", "One oven", "Two shops"])
        XCTAssertEqual(sources("In [[Costs]] all is well. [[costs]] [[Mill]] [[Mill]]"), ["In [[Costs]] all is well.", "Mill"], "each note once")
        XCTAssertEqual(sources("Done. [[A]] [our A](Notes/A.md) [[B#Plan]] [[b]]"), ["Done.", "A", "B#Plan"], "one note, named two ways")
        XCTAssertEqual(sources("The price stands (source: [[Costs]])."), ["The price stands.", "Costs"])
        XCTAssertEqual(sources("The price stands. (See [[Costs]])"), ["The price stands.", "Costs"])
        XCTAssertEqual(sources("Done. ([[A]]) ([[B]])"), ["Done.", "A", "B"])
        XCTAssertEqual(sources("Finito. [[A]], [[B]] e **[[C]]**."), ["Finito.", "A", "B", "C"])
        XCTAssertEqual(sources("Done 🎉 [[A]]"), ["Done 🎉", "A"])
        XCTAssertEqual(sources("Done\n[[A]]\n[[B]]"), ["Done", "A", "B"])
        XCTAssertEqual(sources("**Fonti:** [[Costs]]"), ["**Fonti:**", "Costs"])
        XCTAssertEqual(sources("I read these: [[A]], [[B]]."), ["I read these:", "A", "B"])
        XCTAssertEqual(sources("[[A]] [[B]]"), ["", "A", "B"])
    }

    func testANoteInsideASentenceStaysThere() {
        for text in ["The price is in [[Costs]].", "See [[Costs]], [[Mill]].", "The list [[Costs]]", "Closed. [[Costs]] says why.", "[[Costs]]",
                     "Due. [[2026-12-21]]", "Quoted. `[[Costs]] [[Mill]]`", "Online. https://example.com/a.md", "I asked Dr. [[Rossi]]", "**Owner:** [[Ada]]",
                     "Oven ([[A]]) and mill ([[B]])", "**Prices [[A]] [[B]]**", "The plan. [[plan.pdf]]", "No notes (at all)."] {
            XCTAssertEqual(sources(text), [text])
        }
    }

    func testALongRowFoldsOnlyWhenItHidesTwoOrMore() {
        func fold(_ count: Int) -> Int { ReplySources("Done. " + (1...count).map { "[[N\($0)]]" }.joined(separator: " ")) { _ in false }.fold }
        XCTAssertEqual([1, 4, 5].map(fold), [1, 4, 3])
    }
}
