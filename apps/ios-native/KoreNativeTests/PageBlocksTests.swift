import XCTest
@testable import Kore_Native

/// Pages inside a note (Tauri's sub pages, core sub-page.ts and
/// page-block-plugin.ts): the shared rules of EditorCore/PageBlocks.
final class PageBlocksTests: XCTestCase {
    func testABlockLandsInAnotherNoteOnItsOwn() {
        XCTAssertEqual(BlockOps.landing("  - Book\n    - Seat\n", after: "- Trip ^page-ab12cd\n"), "\n- Book\n  - Seat\n")
        XCTAssertEqual(BlockOps.landing("words", after: "# T\n\n"), "words\n")
        XCTAssertEqual(BlockOps.landing("words\n", after: ""), "words\n")
    }

    func testARuleCannotBeAPage() {
        XCTAssertEqual(PageBlocks.toggled(at: 0, in: "---\n\nx\n"), .refused(PageBlocks.notAPage))
        XCTAssertEqual(PageBlocks.toggled(at: 3, in: "x\n\n* * *\n"), .refused(PageBlocks.notAPage))
    }

    /// `|` marks the caret; the note comes back with the page id as `^page-ID`.
    private func toggled(_ marked: String) -> String {
        let at = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "") as NSString
        switch PageBlocks.toggled(at: at, in: text) {
        case .refused(let why): return why
        case .edit(let range, let replacement):
            return text.replacingCharacters(in: range, with: replacement)
                .replacingOccurrences(of: #"\^page-[a-z0-9]{6}"#, with: "^page-ID", options: .regularExpression)
        }
    }

    func testABlockTurnsIntoAPageKeepingItsWordsAndItsLines() {
        XCTAssertEqual(toggled("- Trip|\n  - Hotel\n"), "- Trip ^page-ID\n  - Hotel\n")
        XCTAssertEqual(toggled("Tr|ip\n\nNext"), "- Trip ^page-ID\n\nNext")
        XCTAssertEqual(toggled("## Trip|"), "- Trip ^page-ID")
        XCTAssertEqual(toggled("> Trip|\n"), "- Trip ^page-ID\n")
        XCTAssertEqual(toggled("- [x] Trip|\n"), "- Trip ^page-ID\n")
        XCTAssertEqual(toggled("  2. Trip|\n"), "  - Trip ^page-ID\n")
        XCTAssertEqual(toggled("+ Trip|\n  - Hotel\n"), "+ Trip ^page-ID\n  - Hotel\n", "a folded bullet is a bullet already")
        XCTAssertEqual(toggled("|"), "- ^page-ID", "an empty line is an empty page")
        XCTAssertEqual(toggled("- |\n"), "- ^page-ID\n")
    }

    func testAPageTurnsBackIntoItsBlock() {
        XCTAssertEqual(toggled("- Tr|ip ^page-abc123\n  - Hotel\n"), "Trip\n- Hotel\n", "its lines come out with it")
        XCTAssertEqual(toggled("- |^page-abc123"), "")
    }

    func testTheItemAroundAnIndentedParagraphIsThePage() {
        XCTAssertEqual(toggled("- Trip\n\n  Som|e words\n"), "- Trip ^page-ID\n\n  Some words\n")
    }

    func testWhatCannotBeAPageSaysWhy() {
        XCTAssertEqual(toggled("- Trip| ^abc123\n"), "Other notes link to this line, so it stays a block.")
        XCTAssertEqual(toggled("```\nco|de\n```\n"), "This block cannot be a page.")
        XCTAssertEqual(toggled("---\nti|tle: x\n---\nBody"), "This block cannot be a page.")
        let table = "| A | B |\n| - | - |\n| x | y |\n" as NSString
        XCTAssertEqual(PageBlocks.toggled(at: 24, in: table), .refused(PageBlocks.notAPage))
    }

    // MARK: Closed pages

    private let trip = """
    Before
    - Trip ^page-abc123
      - Hotel
      - Food ^page-def456
        - Lunch

    After
    """ as NSString

    private func at(_ words: String, in text: NSString) -> Int { text.range(of: words).location }

    func testACardIsThePageBeingClosedNotTheOneBeingRead() {
        let pages = PageBlocks.all(in: trip)
        XCTAssertEqual(pages.map { trip.substring(with: $0.block) }, ["- Trip ^page-abc123\n  - Hotel\n  - Food ^page-def456\n    - Lunch\n", "  - Food ^page-def456\n    - Lunch\n"])
        XCTAssertEqual(PageBlocks.closed(pages, open: .init()), [pages[0]], "a page inside a card has no card")
        XCTAssertEqual(PageBlocks.closed(pages, open: .init(zoom: pages[0].block)), [pages[1]])
        XCTAssertEqual(PageBlocks.closed(pages, open: .init(zoom: pages[1].block)), [], "both are being read")
        XCTAssertEqual(PageBlocks.hiding(at("Lunch", in: trip), pages: pages, open: .init()), pages[1])
        XCTAssertEqual(PageBlocks.hiding(at("Hotel", in: trip), pages: pages, open: .init()), pages[0])
        XCTAssertNil(PageBlocks.hiding(at("Hotel", in: trip), pages: pages, open: .init(zoom: pages[0].block)))
        XCTAssertNil(PageBlocks.hiding(at("After", in: trip), pages: pages, open: .init()))
    }

    func testAPageOpenWhereItIsIsNoCard() {
        let pages = PageBlocks.all(in: trip), outer = PageBlocks.Open(inPlace: [pages[0].id])
        XCTAssertEqual(PageBlocks.closed(pages, open: outer), [pages[1]], "the page inside it is a card")
        XCTAssertEqual(PageBlocks.closed(pages, open: .init(inPlace: [pages[1].id])), [pages[0]], "closed with all it holds")
        XCTAssertEqual(PageBlocks.closed(pages, open: .init(inPlace: Set(pages.map(\.id)))), [])
        XCTAssertNil(PageBlocks.hiding(at("Hotel", in: trip), pages: pages, open: outer))
        XCTAssertEqual(PageBlocks.hiding(at("Lunch", in: trip), pages: pages, open: outer), pages[1])
    }

    /// On the Mac the title of an open page is drawn as the card's is: the
    /// caret steps over it, and what is picked or deleted with it is all of it.
    func testTheTitleOfAPageOpenWhereItIsIsACardOfItsOwnLine() {
        let pages = PageBlocks.all(in: trip), cards = PageBlocks.cards(pages, open: .init(inPlace: [pages[0].id]))
        XCTAssertEqual(cards.map { trip.substring(with: $0.card) }, ["- Trip ^page-abc123\n", "  - Food ^page-def456\n    - Lunch\n"])
        XCTAssertEqual(cards.map(\.isOpen), [true, false])
        let whole = NSRange(location: 0, length: trip.length)
        XCTAssertEqual(PageBlocks.stepped(at("Trip", in: trip), from: 0, over: cards, within: whole, in: trip), NSMaxRange(pages[0].line), "into the page")
        XCTAssertEqual(PageBlocks.stepped(at("Trip", in: trip), from: at("Hotel", in: trip), over: cards, within: whole, in: trip), 6, "out of it")
        let inside = NSRange(location: at("Hotel", in: trip), length: 5)
        XCTAssertEqual(PageBlocks.widened(inside, over: cards), inside)
        XCTAssertEqual(PageBlocks.widened(NSRange(location: 0, length: 9), over: cards), NSRange(location: 0, length: NSMaxRange(pages[0].block)))
        XCTAssertNil(PageBlocks.beside(at("Hotel", in: trip), forward: false, among: cards, in: trip), "in the page")
        XCTAssertEqual(PageBlocks.beside(6, forward: true, among: cards, in: trip), cards[0])
        let empty = "- Empty ^page-abc123\nNext" as NSString
        XCTAssertEqual(PageBlocks.cards(PageBlocks.all(in: empty), open: .init(inPlace: ["page-abc123"])).map(\.isOpen), [false], "nothing to open")
    }

    func testAPageFoldsFromTheStartAndAnEmptyOneNever() throws {
        let fold = try XCTUnwrap(PageBlocks.all(in: trip)[0].fold)
        XCTAssertEqual(trip.substring(with: fold.body), "  - Hotel\n  - Food ^page-def456\n    - Lunch\n")
        XCTAssertTrue(fold.isFolded([]))
        XCTAssertFalse(fold.isFolded(["page-abc123"]))
        XCTAssertNil(PageBlocks.all(in: "- Empty ^page-abc123\nNext")[0].fold)
    }

    func testCodeAndWordsAreNoPages() {
        XCTAssertEqual(PageBlocks.all(in: "```\n- Trip ^page-abc123\n```\nWords ^page-abc123\n- See ^page-abc123 there\n"), [])
    }

    // MARK: The caret

    /// The caret moved from `old` to `new`, as `|` in the note.
    private func stepped(_ text: NSString, from old: String, to new: String, zoom: NSRange? = nil) -> String {
        let cards = PageBlocks.closed(PageBlocks.all(in: text), open: .init(zoom: zoom))
        let caret = PageBlocks.stepped(at(new, in: text), from: at(old, in: text), over: cards, within: zoom ?? NSRange(location: 0, length: text.length), in: text)
        let line = text.substring(with: BlockModel.line(at: caret, in: text)) as NSString
        return line.replacingCharacters(in: NSRange(location: caret - BlockModel.line(at: caret, in: text).location, length: 0), with: "|").trimmingCharacters(in: .newlines)
    }

    func testTheCaretStepsOverACardTheWayItWasGoing() {
        XCTAssertEqual(stepped(trip, from: "Before", to: "Trip"), "|After", "down, past the gap")
        XCTAssertEqual(stepped(trip, from: "After", to: "Lunch"), "Before|", "up")
        XCTAssertEqual(stepped(trip, from: "Before", to: "After"), "|After", "elsewhere it stays")
        let twins = "Top\n- One ^page-aaaaaa\n- Two ^page-bbbbbb\nEnd" as NSString
        XCTAssertEqual(stepped(twins, from: "Top", to: "One"), "|End", "cards back to back")
        XCTAssertEqual(stepped(twins, from: "End", to: "Two"), "Top|")
    }

    func testTheCaretTurnsBackWhereTheNoteEnds() {
        let last = "Top\n- One ^page-aaaaaa" as NSString
        XCTAssertEqual(stepped(last, from: "Top", to: "One"), "Top|")
        let first = "- One ^page-aaaaaa\nEnd" as NSString
        XCTAssertEqual(stepped(first, from: "End", to: "One"), "|End")
        let alone = "- One ^page-aaaaaa" as NSString
        XCTAssertEqual(PageBlocks.stepped(3, from: 0, over: PageBlocks.all(in: alone), within: NSRange(location: 0, length: alone.length), in: alone), 3, "nowhere else to go")
    }

    func testTheCaretNeverStepsOutOfAZoom() {
        let pages = PageBlocks.all(in: trip)
        XCTAssertEqual(stepped(trip, from: "Trip", to: "Food", zoom: pages[0].block), "  - Hotel|", "nothing under it in the zoom")
        let tight = "- Trip ^page-abc123\n  - Hotel\n  - Food ^page-def456\nAfter" as NSString
        XCTAssertEqual(stepped(tight, from: "Trip", to: "Food", zoom: PageBlocks.all(in: tight)[0].block), "  - Hotel|")
        XCTAssertEqual(stepped(trip, from: "Lunch", to: "Food", zoom: pages[0].block), "  - Hotel|")
    }

    func testASelectionTakesACardWhole() {
        let cards = PageBlocks.closed(PageBlocks.all(in: trip), open: .init())
        let range = NSRange(location: 2, length: at("Hotel", in: trip) - 2)
        XCTAssertEqual(trip.substring(with: PageBlocks.widened(range, over: cards)), "fore\n- Trip ^page-abc123\n  - Hotel\n  - Food ^page-def456\n    - Lunch\n")
        XCTAssertEqual(PageBlocks.widened(NSRange(location: 0, length: 6), over: cards), NSRange(location: 0, length: 6))
    }

    func testBackspaceAndDeleteNextToACardMeetTheCard() {
        let cards = PageBlocks.closed(PageBlocks.all(in: trip), open: .init())
        let after = at("After", in: trip)
        XCTAssertEqual(PageBlocks.beside(after, forward: false, among: cards, in: trip), cards[0])
        XCTAssertNil(PageBlocks.beside(after + 1, forward: false, among: cards, in: trip))
        XCTAssertEqual(PageBlocks.beside(6, forward: true, among: cards, in: trip), cards[0])
        XCTAssertNil(PageBlocks.beside(5, forward: true, among: cards, in: trip))
        let list = "- One ^aaaaaa\n- Two ^page-bbbbbb\n- Three" as NSString
        let two = PageBlocks.all(in: list)
        XCTAssertEqual(PageBlocks.beside(at("Three", in: list), forward: false, among: two, in: list), two[0], "after the list marker")
        XCTAssertEqual(PageBlocks.beside(5, forward: true, among: two, in: list), two[0], "before the hidden id")
    }

    // MARK: What a card shows

    func testACardSpellsOutThePagesFirstBlocks() {
        let note = """
        - Trip ^page-abc123
          ## Plan
          Some **bold** words
          - [ ] Book
          - [x] Pay ^aaaaaa
            1. Card
          > Quoted
          - Food ^page-def456
            - Lunch
        """ as NSString
        let rows = PageBlocks.rows(of: PageBlocks.all(in: note)[0], in: note, fences: [])
        XCTAssertEqual(rows, [
            .init(kind: .heading, depth: 0, text: "Plan"),
            .init(kind: .text, depth: 0, text: "Some bold words"),
            .init(kind: .task, depth: 0, text: "Book"),
            .init(kind: .done, depth: 0, text: "Pay"),
            .init(kind: .ordered, depth: 1, text: "Card"),
            .init(kind: .quote, depth: 0, text: "Quoted"),
        ], "six rows at most")
        XCTAssertEqual(rows[0].width, 0.3)
        XCTAssertEqual(rows[1].width, 0.42)
    }

    func testANestedPageAFenceAndAPictureAreOneRowEach() {
        let note = "- Trip ^page-abc123\n  - Food ^page-def456\n    - Lunch\n\n  ```swift\n  let day = 1\n  let two = 2\n  ```\n  ---\n  ![[assets/map.png]]\n  -\n" as NSString
        let page = PageBlocks.all(in: note)[0]
        XCTAssertEqual(PageBlocks.rows(of: page, in: note, fences: BlockModel.fences(in: note)).map(\.text), ["Food", "let day = 1 let two = 2", "map.png", "-"])
        XCTAssertEqual(PageBlocks.rows(of: PageBlocks.all(in: "- Empty ^page-abc123\n")[0], in: "- Empty ^page-abc123\n", fences: []), [])
        XCTAssertEqual(PageBlocks.preview(of: PageBlocks.all(in: trip)[0].body, in: trip), "Hotel · Food · Lunch")
    }

    // MARK: Name

    /// With no name, nothing of its marks reads as one.
    func testAPageWithNoNameHasNone() {
        for mark in ["- ", "  - ", "1. ", "- [ ] ", "- ## ", "- [x] # "] {
            XCTAssertEqual(EmbedSyntax.pageTitle("\(mark)^page-ef34ab"), "", mark)
            XCTAssertEqual(EmbedSyntax.pageTitle("\(mark)Trip ^page-ef34ab"), "Trip", mark)
        }
        XCTAssertEqual(EmbedSyntax.pageTitle("Trip"), "Trip")
    }

    // MARK: Copies

    func testACopyOfAPageIsAPageOfItsOwn() {
        let copy = BlockOps.duplicate(NSRange(location: 7, length: at("\nAfter", in: trip) - 7), in: trip).text
        XCTAssertFalse(copy.contains("abc123") || copy.contains("def456"))
        XCTAssertEqual(copy.replacingOccurrences(of: #"\^page-[a-z0-9]{6}"#, with: "^page-ID", options: .regularExpression),
                       "- Trip ^page-ID\n  - Hotel\n  - Food ^page-ID\n    - Lunch\n")
        XCTAssertEqual(PageBlocks.copied("- One ^abc123\n```\nx ^abc123\n```\n^abc123\nx ^2", in: ""), "- One\n```\nx ^abc123\n```\nx ^2", "a line's id stays with the original")
    }
}
