import XCTest
import UIKit
@testable import Kore_Native

/// A table wider than the page keeps its columns: the words wrap inside them,
/// and a touch, a link and a selection find them there. Long tables stay cheap.
@MainActor
final class TableCellsTests: XCTestCase {
    private static let words = "for a plain sentence that goes on for much longer than a phone is wide, so it has to wrap"
    private static let wide = """
    # Tools

    | Tool | Use it when |
    |---|---|
    | rake | \(words) |
    | [[Watering can\\|can]] | the **tomatoes** by the wall look tired, then \(words) |
    | hoe |  |

    Under the table
    """

    private func opened(_ text: String = wide) -> EditorHarness {
        EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
    }

    private func place(_ h: EditorHarness, _ words: String) -> Int { (h.text as NSString).range(of: words).location }

    private func card(_ h: EditorHarness, _ words: String) -> CardPart? {
        h.view.textStorage.attribute(.koreCard, at: place(h, words), effectiveRange: nil) as? CardPart
    }

    /// The scroll of the note's table, when it is wider than the page.
    private func scroll(_ h: EditorHarness) -> TableScroll? {
        let row = (h.text as NSString).range(of: "\n\n").location + 2
        return (h.view.textStorage.attribute(.koreCard, at: row, effectiveRange: nil) as? CardPart)?.scroll
    }

    /// Where `words` are drawn, in the text view.
    private func rects(_ h: EditorHarness, _ range: NSRange) -> [CGRect] {
        guard let start = h.view.position(from: h.view.beginningOfDocument, offset: range.location),
              let end = h.view.position(from: start, offset: range.length), let span = h.view.textRange(from: start, to: end) else { return [] }
        return h.view.selectionRects(for: span).map(\.rect).filter { $0.width > 1 && $0.height > 1 }
    }

    private func rects(_ h: EditorHarness, _ words: String) -> [CGRect] { rects(h, (h.text as NSString).range(of: words)) }

    private func offset(_ h: EditorHarness, at point: CGPoint) -> Int? {
        h.view.closestPosition(to: point).map { h.view.offset(from: h.view.beginningOfDocument, to: $0) }
    }

    /// An agent's mark, and the page that dims around its lines, stand by these.
    func testARowsWordsAreWhereItsCellsDrawThem() throws {
        let h = opened()
        defer { h.tearDown() }
        let line = (h.text as NSString).lineRange(for: NSRange(location: place(h, "rake"), length: 0))
        let words = try XCTUnwrap(h.view.words(of: line))
        let name = try XCTUnwrap(rects(h, "rake").first), sentence = rects(h, Self.words)
        XCTAssertTrue(words.firstMidY > name.minY && words.firstMidY < name.maxY, "\(words.firstMidY) is not level with \(name)")
        XCTAssertLessThan(words.box.minY, name.midY)
        XCTAssertGreaterThan(words.box.maxY, sentence.map(\.midY).max() ?? 999, "the box holds the whole sentence")
    }

    /// A table can start with a header that says nothing: its mark still has a place.
    func testAHeaderWithNoWordsStillHasItsPlace() throws {
        let h = opened(Self.wide.replacingOccurrences(of: "| Tool | Use it when |", with: "|  |  |"))
        defer { h.tearDown() }
        let header = try XCTUnwrap(h.view.words(of: (h.text as NSString).range(of: "|  |  |\n")))
        let name = try XCTUnwrap(rects(h, "rake").first)
        XCTAssertGreaterThan(header.box.height, 10)
        XCTAssertLessThan(header.firstMidY, name.minY, "over the first row with words")
    }

    /// What an agent wrote far down a table taller than the screen: its mark is
    /// on the header, and on the row itself once the page is past the header.
    func testAMarkFollowsThePageDownATallTable() throws {
        let rows = (1...60).map { "| bed \($0) | \(Self.words) |" }.joined(separator: "\n")
        let text = "# Garden\n\n| Bed | What it takes |\n|---|---|\n\(rows)\n\nUnder it\n"
        let chrome = NoteChromeModel()
        let h = try readInTheScene(text, chrome: chrome)
        defer { h.tearDown() }
        chrome.lineWriters = LineWriters(h.text) { _, line in
            line.hasPrefix("| bed 40 ") ? LineWriter(agent: "Claude", atMs: 1_790_000_000_000, source: .history) : nil
        }
        let ink = try XCTUnwrap(h.coordinator.inkMarks)
        func marks() -> [CGPoint] { h.view.subviews.compactMap { ($0 as? AgentInkMark)?.center } }
        func midY(_ words: String) throws -> CGFloat {
            try XCTUnwrap(h.view.words(of: (h.text as NSString).lineRange(for: (h.text as NSString).range(of: words)))).firstMidY
        }
        ink.refresh()
        for _ in 0..<40 where marks().isEmpty { EditorHarness.spin(0.05) }
        XCTAssertEqual(marks().count, 1, "one mark, on the header")
        XCTAssertEqual(try XCTUnwrap(marks().first).y, try midY("| Bed "), accuracy: 1)

        h.view.contentOffset.y = try midY("| bed 40 ") - 300
        h.view.layoutIfNeeded()
        settle(h)
        XCTAssertEqual(marks().count, 1, "still one, on its own row")
        XCTAssertEqual(try XCTUnwrap(marks().first).y, try midY("| bed 40 "), accuracy: 1)

        h.view.contentOffset.y = 0
        h.view.layoutIfNeeded()
        EditorHarness.spin(0.1)
        XCTAssertEqual(try XCTUnwrap(marks().first).y, try midY("| Bed "), accuracy: 1, "back on the header")
    }

    /// A jump down a table whose lines are not measured yet: the mark is laid
    /// by a guess of what is above, and finds its row once that is known, with
    /// nothing else asking the page for a layout.
    func testAMarkFindsItsRowOnceTheLinesAboveAreMeasured() throws {
        let rows = (1...60).map { "| bed \($0) | \(Self.words) |" }.joined(separator: "\n")
        let chrome = NoteChromeModel()
        let h = try readInTheScene("# Garden\n\n| Bed | What it takes |\n|---|---|\n\(rows)\n\nUnder it\n", chrome: chrome)
        defer { h.tearDown() }
        let fill = try XCTUnwrap(h.view.fill)
        fill.isActive = false
        fill.styleAll()
        // Back to guesses, whatever the opening had time to measure.
        fill.hiddenLinesChanged()
        chrome.lineWriters = LineWriters(h.text) { _, line in
            line.hasPrefix("| bed 40 ") ? LineWriter(agent: "Claude", atMs: 1_790_000_000_000, source: .history) : nil
        }
        func mark() -> CGFloat? { h.view.subviews.lazy.compactMap { ($0 as? AgentInkMark)?.center.y }.first }
        let row = (h.text as NSString).lineRange(for: (h.text as NSString).range(of: "| bed 40 "))
        func rowMidY() throws -> CGFloat { try XCTUnwrap(h.view.words(of: row)).firstMidY }
        try XCTUnwrap(h.coordinator.inkMarks).refresh()
        for _ in 0..<40 where mark() == nil { EditorHarness.spin(0.05) }

        h.view.contentOffset.y = try rowMidY() - 300
        h.view.layoutIfNeeded()
        EditorHarness.spin(0.1)
        XCTAssertFalse(fill.isFull, "lines still wait for their heights")
        let guessed = try rowMidY()

        fill.isActive = true
        settle(h)
        let settled = try rowMidY()
        XCTAssertGreaterThan(abs(settled - guessed), 1, "the row stands elsewhere than guessed")
        XCTAssertEqual(try XCTUnwrap(mark()), settled, accuracy: 1)
    }

    /// A sync or an undo takes away the end of the note, the lowest mark's row
    /// with it: the next frame drops that mark and keeps the one above.
    func testAMarkGoesWithTheEndOfTheNote() throws {
        let rows = (1...60).map { "| bed \($0) | \(Self.words) |" }.joined(separator: "\n")
        let chrome = NoteChromeModel()
        let h = try readInTheScene("# Garden\n\n| Bed | What it takes |\n|---|---|\n\(rows)\n", chrome: chrome)
        defer { h.tearDown() }
        settle(h)
        chrome.lineWriters = LineWriters(h.text) { _, line in
            line.hasPrefix("| bed 2 ") || line.hasPrefix("| bed 50 ") ? LineWriter(agent: "Claude", atMs: 1_790_000_000_000, source: .history) : nil
        }
        func marks() -> [CGFloat] { h.view.subviews.compactMap { ($0 as? AgentInkMark)?.center.y } }
        func row(_ words: String) -> NSRange { (h.text as NSString).lineRange(for: (h.text as NSString).range(of: words)) }
        func midY(_ words: String) throws -> CGFloat { try XCTUnwrap(h.view.words(of: row(words))).firstMidY }
        try XCTUnwrap(h.coordinator.inkMarks).refresh()
        for _ in 0..<40 where marks().isEmpty { EditorHarness.spin(0.05) }
        // Past the header, where each row wears its own.
        h.view.contentOffset.y = try midY("| bed 2 ") - h.view.adjustedContentInset.top - 60
        h.view.layoutIfNeeded()
        EditorHarness.spin(0.1)
        XCTAssertEqual(marks().count, 2, "row 50 wears one too, far under the screen")
        XCTAssertNotNil(h.view.textOnScreen(around: 0), "TextKit names the text on screen")

        let cut = row("| bed 20 ").location
        XCTAssertGreaterThan(row("| bed 50 ").location, cut)
        h.view.textStorage.replaceCharacters(in: NSRange(location: cut, length: h.view.textStorage.length - cut), with: "")
        h.view.onFollow?()
        XCTAssertEqual(marks().count, 1, "the row that went took its mark")
        settle(h)
        XCTAssertEqual(try XCTUnwrap(marks().first), try midY("| bed 2 "), accuracy: 1)
    }

    /// A note only read, in the app's own scene: a window of no scene gives the
    /// page no layout it asks for, and a caret takes the page back to itself.
    private func readInTheScene(_ text: String, chrome: NoteChromeModel) throws -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0), chrome: chrome)
        h.window.windowScene = try EditorHarness.scene()
        h.window.makeKeyAndVisible()
        EditorHarness.spin(0.3)
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.2)
        return h
    }

    /// Until every line has its height, asking the page for no layout.
    private func settle(_ h: EditorHarness) {
        for _ in 0..<500 where h.view.fill?.isFull == false { EditorHarness.spin(0.02) }
        XCTAssertEqual(h.view.fill?.isFull, true, "the note filled in")
        EditorHarness.spin(0.1)
    }

    // MARK: Drawing

    func testATableWiderThanThePageShowsColumnsNotPipes() throws {
        let h = opened()
        defer { h.tearDown() }
        let row = (h.text as NSString).lineRange(for: NSRange(location: place(h, "| rake"), length: 0))
        for offset in row.location..<NSMaxRange(row) where (h.text as NSString).character(at: offset) == 124 {
            XCTAssertLessThan((h.view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont)?.pointSize ?? 99, 1, "a pipe shows at \(offset)")
        }
        let columns = try XCTUnwrap(card(h, "rake")).columns
        XCTAssertEqual(columns.count, 3)
        XCTAssertEqual(columns, card(h, "Watering")?.columns, "the rows share their columns")
        XCTAssertEqual(columns.last ?? 0, h.coordinator.styler.contentWidth, accuracy: 0.5, "the table fills the page")
        let edge = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
        let sentence = rects(h, Self.words)
        XCTAssertGreaterThan(sentence.count, 2, "the sentence wraps")
        for line in sentence {
            XCTAssertGreaterThanOrEqual(line.minX, edge + columns[1], "inside its column")
            XCTAssertLessThanOrEqual(line.maxX, edge + columns[2], "inside its column")
        }
        let name = try XCTUnwrap(rects(h, "rake").first), under = try XCTUnwrap(rects(h, "Watering can\\|can").last)
        XCTAssertEqual(name.minY, sentence[0].minY, accuracy: 1, "a row's cells start on one line")
        XCTAssertGreaterThan(under.minY, sentence.map(\.maxY).max() ?? 0, "the next row starts under the whole sentence")
    }

    func testTheCaretsRowShowsItsMarkdownAndTheOthersStay() {
        let h = opened()
        defer { h.tearDown() }
        h.caret(place(h, "rake"))
        XCTAssertNil(card(h, "rake")?.cells)
        XCTAssertGreaterThan((h.view.textStorage.attribute(.font, at: place(h, "| rake"), effectiveRange: nil) as? UIFont)?.pointSize ?? 0, 1)
        XCTAssertNotNil(card(h, "Watering")?.cells)
    }

    /// Nothing under a row moves as the caret comes, types and goes: its
    /// Markdown keeps the room its cells had.
    func testTheRowsUnderTheCaretsRowStay() throws {
        for name in ["Use it when", "rake", "tomatoes", "hoe"] {
            let h = opened()
            defer { h.tearDown() }
            let end = (h.text as NSString).length
            let foot = { () throws -> CGFloat in try XCTUnwrap(self.rects(h, "Under the table").first).minY }
            let before = try foot()
            h.caret(place(h, name))
            XCTAssertNil(card(h, name)?.cells, "\(name): the caret's row shows its Markdown")
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): the caret came")
            h.type(" ")
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): a key")
            h.caret(end + 1)
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): the caret went")
        }
    }

    /// What changed in a version shows inside the cells too.
    func testAnOverlayReachesTheCells() throws {
        let h = opened()
        defer { h.tearDown() }
        let words = (h.text as NSString).range(of: "tomatoes")
        h.coordinator.styler.overlays = [(words, [.backgroundColor: UIColor.red])]
        h.coordinator.styler.restyleAll(h.view.textStorage)
        let cell = try XCTUnwrap(card(h, "Watering")?.cells?.cells.last)
        XCTAssertEqual(cell.text.attribute(.backgroundColor, at: (cell.text.string as NSString).range(of: "tomatoes").location, effectiveRange: nil) as? UIColor, .red)
    }

    /// The tables people and agents write, each drawn as a reader expects it.
    func testEveryTableShowsRight() throws {
        for sample in TableSample.written + TableSample.made(40, seed: 27) + TableSample.made(20, seed: 5, columns: 5...9) {
            let h = opened(sample.note)
            defer { h.tearDown() }
            let edge = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
            let scroll = scroll(h)
            let faults = sample.faults(width: max(h.coordinator.styler.contentWidth, scroll?.total ?? 0)) { place in
                (h.view.textStorage.attribute(.font, at: place, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 <= 1
            } lines: { words in
                // A table wider than the page shows the column first.
                scroll?.reveal(EditorSyntax.column(at: words.location, in: h.text as NSString))
                return rects(h, words).map { $0.offsetBy(dx: (scroll?.offset ?? 0) - edge, dy: 0) }
            }
            XCTAssertEqual(faults, [], "\(sample.name)\n\(sample.note)")
        }
    }

    // MARK: Touch

    func testATouchOnACellAnswersWithItsWords() throws {
        let h = opened()
        defer { h.tearDown() }
        for words in ["rake", "tomatoes", "wall look"] {
            let range = (h.text as NSString).range(of: words), frame = try XCTUnwrap(rects(h, words).first)
            let hit = try XCTUnwrap(offset(h, at: CGPoint(x: frame.midX, y: frame.midY)))
            XCTAssertTrue(hit > range.location && hit < NSMaxRange(range), "\(words): \(hit) outside \(range)")
        }
        let columns = try XCTUnwrap(card(h, "hoe")).columns
        let hoe = try XCTUnwrap(rects(h, "hoe").first)
        XCTAssertEqual(offset(h, at: CGPoint(x: hoe.minX + columns[1] + 20, y: hoe.midY)), place(h, "| hoe |  |") + 8, "an empty cell takes the caret")
    }

    func testALinkInACellOpens() throws {
        let h = opened()
        defer { h.tearDown() }
        let row = place(h, "| [[Watering")
        let can = try XCTUnwrap(rects(h, NSRange(location: row + 18, length: 3)).first)
        XCTAssertEqual(h.coordinator.link(at: CGPoint(x: can.midX, y: can.midY), in: h.view), "Watering can")
    }

    func testASelectionLightsWholeRows() throws {
        let h = opened()
        defer { h.tearDown() }
        let text = h.text as NSString, first = text.range(of: "| Tool"), last = text.range(of: "Under the")
        let lit = rects(h, NSRange(location: first.location, length: NSMaxRange(last) - first.location))
        for words in ["Use it when", "rake", "Watering can\\|can", "hoe"] {
            let cell = try XCTUnwrap(rects(h, words).first)
            XCTAssertTrue(lit.contains { $0.contains(CGPoint(x: cell.midX, y: cell.midY)) && $0.width > h.coordinator.styler.contentWidth - 2 }, "\(words) is not lit")
        }
    }

    // MARK: Speed

    private static let long = "| Plant | What it needs | Seen |\n|---|---|---|\n"
        + (0..<600).map { "| plant \($0) | \(words) \($0) | [[Page \($0)\\|bed]] |\n" }.joined() + "\nThe end\n"

    /// Days, web links and tags read as pills, wider or narrower than what is
    /// written: the next column stands in line past them all.
    func testAPillKeepsTheNextColumnInLine() throws {
        let h = opened("Words\n\n| Seen | Bed |\n|---|---|\n| 2019-05-14 | one |\n| [[2019-05-15]] | two |\n| [Seeds](https://example.com/seeds) | three |\n| #garden | four |\n| soon | five |\n\nEnd")
        defer { h.tearDown() }
        let words = try ["one", "two", "three", "four", "five"].map { try XCTUnwrap(rects(h, $0).first, $0).minX }
        XCTAssertLessThan(try XCTUnwrap(words.max()) - (try XCTUnwrap(words.min())), 1, "\(words)")
        let page = h.coordinator.styler.tablePage(in: h.view.textStorage), first = try XCTUnwrap(rects(h, "soon").first).minX
        for pill in ["2019-05-14", "[[2019-05-15]]", "[Seeds](https://example.com/seeds)", "#garden"] {
            XCTAssertLessThan(first + page.measure(pill, false), words[0], pill)
        }
    }

    /// Throwaway: why words in the third column of a wide table have no frame.
    private func say(_ line: String) { XCTFail(line.replacingOccurrences(of: "\n", with: " / ")) }

    /// Throwaway: what is drawn where each pill of the wide table should be.
    func testZProbeOfTheWidePills() throws {
        let more = (1...8).map { " column \($0) |" }.joined(), rule = String(repeating: "---|", count: 10)
        let h = opened("Words\n\n| Seen | Time |\(more)\n|\(rule)\n| first<br>[[2019-05-16]] | @16:30 |\(more)\n\nEnd")
        defer { h.tearDown() }
        let row = try XCTUnwrap(card(h, "first")?.cells)
        let edge = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
        let words = try XCTUnwrap(rects(h, "first").first)
        let font = Tokens.prose(Tokens.bodySize), middle = words.maxY + font.descender - font.capHeight / 2
        EditorHarness.spin(0.1)
        let page = Drawing(h.view)
        say("[pill] words \(words) middle \(middle) edge \(edge) pill \(DateChip.height) row \(row.height) scroll \(row.scroll?.offset ?? -1) of \(row.scroll?.width ?? -1) view \(h.view.bounds)")
        for index in 0...1 {
            let cell = row.cells[index]
            let fonts = (0..<cell.text.length).map { (cell.text.attribute(.font, at: $0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0 }
            let kerns = (0..<cell.text.length).map { (cell.text.attribute(.kern, at: $0, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0 }
            let chips = (cell.text.attribute(.koreChips, at: 0, effectiveRange: nil) as? DateChips)?.chips ?? []
            say("[pill] cell \(index) left \(cell.left) wide \(cell.width) letters \(Array(cell.text.string.utf16)) fonts \(fonts) kerns \(kerns) chips \(chips.map { "\($0.index) \($0.label) \($0.width)" })")
            for reach in [CGFloat(4), DateChip.radius + 1, 40] {
                let x = edge + cell.left + reach, from = words.minY - 14
                // Each run of rows in one colour, from over the row to under it.
                var runs: [String] = [], last: [UInt8] = []
                for y in stride(from: from, through: words.maxY + words.height + 26, by: 0.5) {
                    let colour = page.pixel(x, y)
                    if colour != last { runs.append(String(format: "%.1f:%d-%d-%d", y - middle, colour[0], colour[1], colour[2])); last = colour }
                }
                say("[pill] cell \(index) at \(reach): \(runs.joined(separator: " "))")
            }
        }
    }

    func testZProbeOfTheThirdColumn() throws {
        let more = (1...8).map { " column \($0) |" }.joined(), rule = String(repeating: "---|", count: 11)
        for cell in ["first<br>[[2019-05-16]]", "first", "first<br>second"] {
            for days in ["2019-05-14 | @16:30", "one | two"] {
                let h = opened("Words\n\n| Day | Time | Seen |\(more)\n|\(rule)\n| \(days) | \(cell) |\(more)\n\nEnd")
                defer { h.tearDown() }
                let row = try XCTUnwrap(card(h, "first")?.cells), range = (h.text as NSString).range(of: "first")
                let line = (h.text as NSString).lineRange(for: range), local = NSRange(location: range.location - line.location, length: 5)
                say("[cell] \(days) | \(cell)")
                say("[cell]  edges \(row.scroll?.edges ?? []) width \(row.scroll?.width ?? -1) offset \(row.scroll?.offset ?? -1) content \(h.coordinator.styler.contentWidth) body \(Tokens.bodySize) screen \(UIScreen.main.bounds.width)")
                say("[cell]  cell \(row.cells[2].range) left \(row.cells[2].left) wide \(row.cells[2].width) asked \(local) letters \(Array(row.cells[2].text.string.utf16))")
                say("[cell]  in cells \(row.rects(of: local)) letters \(row.letterRects(of: local)) page \(rects(h, "first"))")
                EditorHarness.spin(0.3)
                h.view.layoutIfNeeded()
                say("[cell]  later \(rects(h, "first"))")
                row.scroll?.reveal(2)
                say("[cell]  shown offset \(row.scroll?.offset ?? -1) \(rects(h, "first"))")
            }
        }
    }

    /// A day, a time or a day's link hides every letter it is written with:
    /// with no word on its line, its pill still shows whole and level with
    /// the words beside it.
    func testADayAloneOnACellsLineShowsItsWholePill() throws {
        let more = (1...8).map { " column \($0) |" }.joined(), rule = String(repeating: "---|", count: 10)
        // Each cell with a pill, and how many lines down it is.
        let tables: [(rows: String, first: String, scrolls: Bool, pills: [(cell: Int, line: CGFloat)])] = [
            ("| Day | Why |\n|---|---|\n| 2019-05-14 | \(Self.words) |", "for a", false, [(0, 0)]),
            ("| Seen | Time |\(more)\n|\(rule)\n| first<br>[[2019-05-16]] | @16:30 |\(more)", "first", true, [(0, 1), (1, 0)]),
        ]
        for table in tables {
            let h = opened("Words\n\n\(table.rows)\n\nEnd")
            defer { h.tearDown() }
            let row = try XCTUnwrap(card(h, table.first)?.cells, table.rows)
            XCTAssertEqual(row.scroll != nil, table.scrolls, table.rows)
            // What a wash inks (Focus mode, Find) is what keeps a font that shows.
            for pill in table.pills where pill.line == 0 {
                let text = row.cells[pill.cell].text
                text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, run, _ in
                    guard let font = font as? UIFont, font.pointSize > 1 else { return }
                    XCTAssertEqual((text.string as NSString).substring(with: run), "\u{A0}", "a letter under the pill in cell \(pill.cell) of \(table.rows)")
                }
            }
            let edge = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
            let words = try XCTUnwrap(rects(h, table.first).first, table.rows)
            let font = Tokens.prose(Tokens.bodySize), middle = words.maxY + font.descender - font.capHeight / 2
            EditorHarness.spin(0.1)
            let page = Drawing(h.view)
            for pill in table.pills {
                let center = middle + pill.line * words.height, reach = DateChip.height / 2 + 4
                // Inside the pill, before its words and past its round corner.
                let left = edge + row.cells[pill.cell].left + DateChip.radius + 1
                let drawn = try XCTUnwrap(page.span(at: left, in: center - reach...center + reach), "no pill in cell \(pill.cell) of \(table.rows)")
                XCTAssertEqual(drawn.upperBound - drawn.lowerBound, DateChip.height, accuracy: 1.5, "cut in cell \(pill.cell) of \(table.rows)")
                XCTAssertEqual((drawn.lowerBound + drawn.upperBound) / 2, center, accuracy: 1.5, "not level in cell \(pill.cell) of \(table.rows)")
            }
        }
    }

    /// A key in a cell draws its own row again, not the table.
    func testAKeyRestylesOneRow() throws {
        let h = opened()
        defer { h.tearDown() }
        h.caret(place(h, "for a plain") + 5)
        let others = try XCTUnwrap(card(h, "hoe"))
        h.view.insertText("x")
        XCTAssertTrue(card(h, "hoe") === others, "a row far from the key was styled again")
    }

    func testALongTableIsMeasuredOnceAndToItsEnd() {
        let text = Self.long as NSString
        var layout = EditorSyntax.TableLayout(), measured = 0, rows = 0, offset = 0
        let page = EditorSyntax.TablePage(width: 350, pad: 12, margin: 8) { raw, _ in measured += 1; return CGFloat(raw.count) * 8 }
        while offset < text.length {
            let line = text.lineRange(for: NSRange(location: offset, length: 0))
            if layout.advance(text, line, active: false, on: page) { rows += 1 }
            offset = NSMaxRange(line)
        }
        XCTAssertEqual(rows, 602)
        XCTAssertLessThanOrEqual(measured, 601 * 3 + 3, "each cell once, and each column's longest word")
    }

    /// Added up letter by letter, words are as wide as the page sets them, and
    /// never narrower: a column shared out by them has room for its words.
    func testWordsAddedUpAreAsWideAsTheyAreSet() throws {
        let h = opened()
        defer { h.tearDown() }
        let page = h.coordinator.styler.tablePage(in: h.view.textStorage)
        for words in ["a sentence of plain words, number 12", "Perché no? “Così” — già", "12,023 at 14:30"] {
            for heavy in [false, true] {
                let set = page.measure(words, heavy), added = try XCTUnwrap(page.added(Array(words.utf16)[...], heavy), words)
                XCTAssertGreaterThanOrEqual(added, set - 1, words)
                XCTAssertLessThanOrEqual(added, set * 1.02 + 1, words)
            }
        }
        XCTAssertNil(page.added(Array("tea 🌱".utf16)[...], false), "left to the page to measure")
    }

    /// The one time a long table is measured whole, as it opens.
    func testMeasuringALongTableDoesNotHoldThePage() {
        let h = opened()
        defer { h.tearDown() }
        let text = Self.long as NSString, page = h.coordinator.styler.tablePage(in: h.view.textStorage)
        var layout = EditorSyntax.TableLayout()
        let began = DispatchTime.now().uptimeNanoseconds
        XCTAssertTrue(layout.advance(text, text.lineRange(for: NSRange(location: 0, length: 0)), active: false, on: page))
        let spent = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        print("long_table_measure_ms \(spent)")
        XCTAssertLessThan(spent, 50)
    }

    /// Flinging through a table of 600 rows, 40 points a frame: laying out and
    /// drawing what comes into view stays inside a 120 Hz frame.
    func testScrollingALongTableKeepsUp() {
        let h = EditorHarness(raw: Self.long, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        var frames: [Double] = []
        for frame in 1...240 {
            let began = DispatchTime.now().uptimeNanoseconds
            h.view.contentOffset.y = CGFloat(frame) * 40
            h.view.layoutIfNeeded()
            CATransaction.flush()
            frames.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
            EditorHarness.spin(0)
        }
        frames.sort()
        print("long_table_scroll_ms median \(frames[120]) p95 \(frames[228]) max \(frames[239])")
        XCTAssertLessThan(frames[120], 8.3)
        XCTAssertLessThan(frames[239], 50, "a frame held the page")
    }

    /// Sync writing in a long table far from the page styles that line now
    /// and the rest over the next frames.
    func testAnEditFarDownALongTableDoesNotHoldThePage() {
        let h = EditorHarness(raw: Self.long, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let place = place(h, "plant 590 ")
        let began = DispatchTime.now().uptimeNanoseconds
        h.view.textStorage.replaceCharacters(in: NSRange(location: place, length: 0), with: "a much longer name for ")
        let spent = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        print("long_table_far_edit_ms \(spent)")
        XCTAssertLessThan(spent, 50)
    }

    /// Select all in a table of 600 rows: the page asks for the tint of the
    /// selection, which has its rows near the screen alone. Rects of a range
    /// that isn't selected are all worked out, and nobody waits for those.
    func testSelectingALongTableIsQuick() {
        let h = EditorHarness(raw: Self.long, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let all = h.view.textRange(from: h.view.beginningOfDocument, to: h.view.endOfDocument)!
        let began = DispatchTime.now().uptimeNanoseconds
        h.view.selectedTextRange = all
        _ = h.view.selectionRects(for: all)
        let spent = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        print("long_table_select_all_ms \(spent)")
        XCTAssertLessThan(spent, 50)
    }

    /// Typing in a table of 600 rows, styling and layout: the median key is
    /// within the 16 ms a keystroke has.
    func testTypingInALongTableKeepsUp() {
        let h = EditorHarness(raw: Self.long, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.caret(place(h, "plant 3 ") + 12)
        var keys: [Double] = []
        for _ in 0..<30 {
            let began = DispatchTime.now().uptimeNanoseconds
            h.view.insertText("x")
            h.view.layoutIfNeeded()
            keys.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
            EditorHarness.spin(0)
        }
        let median = keys.sorted()[keys.count / 2]
        print("long_table_key_ms \(median)")
        XCTAssertLessThan(median, 16)
    }
}

/// The columns' widths alone (`EditorSyntax.TableLayout`), eight points a letter.
final class TableColumnsTests: XCTestCase {
    private var measured = 0
    private lazy var page = EditorSyntax.TablePage(width: 350, pad: 12, margin: 8) { [unowned self] raw, _ in
        measured += 1
        return CGFloat(EditorSyntax.cellWords(raw.trimmingCharacters(in: .whitespaces)).count) * 8
    }

    private func layout(_ text: String) -> EditorSyntax.TableLayout {
        var layout = EditorSyntax.TableLayout()
        let text = text as NSString
        XCTAssertTrue(layout.advance(text, text.lineRange(for: text.range(of: "|")), active: false, on: page))
        return layout
    }

    private let sentence = "a sentence of plain words that goes on for much longer than a phone is wide"

    func testAShortColumnKeepsItsWordsAndTheLongOneTakesTheRest() {
        let table = layout("| Name | Use |\n|---|---|\n| tea | \(sentence) |")
        XCTAssertTrue(table.wraps)
        XCTAssertEqual(table.edges, [0, 72, 350])
        XCTAssertEqual(table.widths, [48, 254])
    }

    func testTwoLongColumnsShareThePage() {
        let table = layout("| Name | Pros | Cons |\n|---|---|---|\n| Tea | \(sentence) | \(sentence) |")
        XCTAssertEqual(table.widths[1], table.widths[2], accuracy: 1)
        XCTAssertEqual(table.edges.last, 350)
    }

    func testAWordOutOfMeasureLeavesRoomForTheOthers() {
        let table = layout("| Name | Address |\n|---|---|\n| \(sentence) | \(String(repeating: "x", count: 120)) |")
        XCTAssertGreaterThanOrEqual(table.widths[0], 100)
    }

    /// Typing measures its own row, and moves the others only when a column moved.
    func testAnEditMeasuresItsRowAlone() {
        var text = "| Name | Use |\n|---|---|\n| tea | \(sentence) |\n| cup | none |\n" as NSString
        var table = layout(text as String)
        for (old, new, change) in [("wide", "wider", EditorSyntax.TableLayout.Change.words), ("cup", "a cup and a saucer", .columns), ("none |", "none |\n| tray | one |", .elsewhere)] {
            let place = text.range(of: old)
            text = text.replacingCharacters(in: place, with: new) as NSString
            let lines = text.paragraphRange(for: NSRange(location: place.location, length: (new as NSString).length))
            measured = 0
            let found = table.edit(text, lines, delta: (new as NSString).length - place.length, on: page)
            XCTAssertEqual(found, change, new)
            XCTAssertLessThanOrEqual(measured, 4, "two cells, and each column's longest word")
            guard change != .elsewhere else { continue }
            let fresh = layout(text as String)
            XCTAssertEqual(table.edges, fresh.edges, new)
            XCTAssertEqual(table.rows, fresh.rows, new)
        }
    }
    /// Lines written over or under a table move it; it is not read again.
    func testAnEditBesideATableMeasuresNothing() {
        var text = "Plants\n\n| Name | Use |\n|---|---|\n| tea | \(sentence) |\n\nThe end\n" as NSString
        var table = layout(text as String)
        for (old, new) in [("Plants", "My plants"), ("The end", "The very end"), ("My plants\n", "My plants\n\nof this year\n")] {
            let place = text.range(of: old), length = (new as NSString).length
            text = text.replacingCharacters(in: place, with: new) as NSString
            measured = 0
            XCTAssertEqual(table.edit(text, text.paragraphRange(for: NSRange(location: place.location, length: length)), delta: length - place.length, on: page), .elsewhere)
            XCTAssertTrue(table.advance(text, text.lineRange(for: text.range(of: "| tea")), active: false, on: page))
            XCTAssertEqual(measured, 0, new)
            XCTAssertEqual(table.rows, layout(text as String).rows, new)
        }
    }
}
