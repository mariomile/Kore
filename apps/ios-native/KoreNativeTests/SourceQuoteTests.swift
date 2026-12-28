import XCTest
@testable import Kore_Native

/// The lines a page's foot quotes from its sources: as their note shows them,
/// the words about the page apart.
final class SourceQuoteTests: XCTestCase {
    /// The lines of `text` that link to Harbour plan, with those links in ⟦⟧.
    private func quotes(_ text: String) -> [(offset: Int?, isDone: Bool?, line: String)] {
        let offsets = [#"\[\[Harbour plan"#, #"\[the plan\]\("#].flatMap { pattern in
            try! NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map(\.range.location)
        }
        return QuotedSource(text).quotes(ofLinksAt: offsets).map { ($0.offset, $0.isDone, marked($0)) }
    }

    private func marked(_ quote: SourceQuote) -> String {
        quote.pieces.map { piece in
            switch piece {
            case .words(let words): words
            case .here(let words): "⟦\(words)⟧"
            }
        }.joined()
    }

    private func line(_ text: String) -> String? { quotes(text).first?.line }

    func testALineReadsWithoutItsMarkdown() {
        XCTAssertEqual(line("## Log for [[Harbour plan]]"), "Log for ⟦Harbour plan⟧")
        XCTAssertEqual(line("- ## Log for [[Harbour plan]]"), "Log for ⟦Harbour plan⟧")
        XCTAssertEqual(line("- [ ] ### Log for [[Harbour plan]]"), "Log for ⟦Harbour plan⟧")
        XCTAssertEqual(line("> [!note] On [[Harbour plan]] *today* with 2 * 3 and snake_case_name"), "On ⟦Harbour plan⟧ today with 2 * 3 and snake_case_name")
        XCTAssertEqual(line("| Berth | [[Harbour plan\\|plan]] | free |"), "Berth · ⟦plan⟧ · free")
        XCTAssertEqual(line("- **Moor** the `boats`, [web](https://example.com) and ==light==: [[Harbour plan|it]] ^abc-12"), "Moor the boats, web and light: ⟦it⟧")
        XCTAssertEqual(line("See [the plan](Harbour%20plan.md) for more"), "See ⟦the plan⟧ for more")
        XCTAssertEqual(line("1. first [[Folder/Buoy list#Winches]] then [[Harbour plan]]"), "first Buoy list then ⟦Harbour plan⟧")
        XCTAssertEqual(line("![[Harbour plan]]"), "⟦Harbour plan⟧")
    }

    func testATaskSaysWhetherItIsDone() {
        let found = quotes("- [ ] !! Call about [[Harbour plan]]\n- [x] Read [[Harbour plan]]\n- Not a task, [[Harbour plan]]\n")
        XCTAssertEqual(found.map(\.isDone), [false, true, nil])
        XCTAssertEqual(found.map(\.line), ["Call about ⟦Harbour plan⟧", "Read ⟦Harbour plan⟧", "Not a task, ⟦Harbour plan⟧"])
    }

    /// Every line that links here, once, where it opens in the note.
    func testEachLinkingLineIsQuotedOnceInOrder() {
        let text = "# Log\nTwice [[Harbour plan]], and [[Harbour plan]] again\nnothing\nLast [[Harbour plan]]\n"
        let found = quotes(text)
        XCTAssertEqual(found.map(\.line), ["Twice ⟦Harbour plan⟧, and ⟦Harbour plan⟧ again", "Last ⟦Harbour plan⟧"])
        XCTAssertEqual(found.map(\.offset), ["Twice", "Last"].map { (text as NSString).range(of: $0).location })
    }

    /// A property names its field and has no line to open.
    func testAPropertyIsQuotedByItsField() {
        let found = quotes("""
        ---
        project: "[[Harbour plan]]"
        people:
          - "[[Ada Lovelace]]"
          - '[[Harbour plan|the plan]]'
        related: ["[[Buoy list]]", "[[Harbour plan]]"]
        ---
        """)
        XCTAssertEqual(found.map(\.line), ["project: ⟦Harbour plan⟧", "people: ⟦the plan⟧", "related: Buoy list, ⟦Harbour plan⟧"])
        XCTAssertEqual(found.map(\.offset), [nil, nil, nil])
    }

    /// A long line is cut around the link, which always shows.
    func testALongLineKeepsItsLinkInSight() throws {
        let long = String(repeating: "moor ", count: 200) + "[[Harbour plan]]" + String(repeating: " tide", count: 300)
        let found = try XCTUnwrap(line(long))
        XCTAssertTrue(found.hasPrefix("…moor "), found)
        XCTAssertTrue(found.contains("⟦Harbour plan⟧ tide"), found)
        XCTAssertLessThan(found.count, 700, "a little more than three lines hold")
    }

    /// The note changed since the index read it: nothing false is quoted.
    func testAPlaceWithNoLinkGivesNoQuote() {
        XCTAssertEqual(QuotedSource("Moor [[Harbour plan]]").quotes(ofLinksAt: [0, 900, -1]), [])
        XCTAssertEqual(QuotedSource("").quotes(ofLinksAt: [0]), [])
    }

    func testAMentionIsQuotedAsItIsWritten() throws {
        let note = "first\n- The harbour plan is **set**\nlast"
        let hit = (note as NSString).range(of: "harbour plan")
        let quote = QuotedSource(note).quote(ofWordsAt: hit.location..<NSMaxRange(hit))
        XCTAssertEqual(marked(quote), "The ⟦harbour plan⟧ is set")
        XCTAssertEqual(quote.offset, 6)
    }
}
