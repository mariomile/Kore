import AppKit
import XCTest
@testable import Kore_Native

/// A table wider than the page keeps its columns, the words wrapped inside
/// them; a click, a link's frame and the selection find them there.
@MainActor
final class TableCellsTests: XCTestCase {
    private let words = "for a plain sentence that goes on for much longer than the column is wide, so it has to wrap"
    private var note: String { "Tools.\n\n| Tool | Use it when |\n|---|---|\n| rake | \(words) |\n| [[Watering can\\|can]] | the tomatoes look tired, then \(words) |\n| hoe |  |\n\nUnder it.\n" }

    /// What the text view only points to: its layout delegate and its styler.
    private var kept: [AnyObject] = []

    override func tearDown() {
        kept = []
        super.tearDown()
    }

    /// The note in a text view set and styled as the editor does.
    private func opened(_ text: String? = nil) throws -> (view: MacNoteTextView, styler: MacMarkdownStyler, text: NSString) {
        let styler = MacMarkdownStyler(), layout = MacEditorLayout()
        styler.titleFromFirstHeading = false
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 900)
        view.textContainer?.lineFragmentPadding = 0
        view.textLayoutManager?.delegate = layout
        layout.host = view
        view.textStorage?.delegate = styler
        styler.setColumnWidth(360, in: try XCTUnwrap(view.textStorage))
        view.string = text ?? note
        kept += [view, styler, layout]
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let page = try XCTUnwrap(view.textLayoutManager)
        page.ensureLayout(for: page.documentRange)
        return (view, styler, view.string as NSString)
    }

    private func row(_ view: MacNoteTextView, _ words: String) -> MacTableRow? {
        view.textStorage?.attribute(.macTable, at: (view.string as NSString).range(of: words).location, effectiveRange: nil) as? MacTableRow
    }

    func testTheWordsWrapInsideTheirColumns() throws {
        let (view, _, text) = try opened()
        let cells = try XCTUnwrap(row(view, "rake")?.cells)
        XCTAssertEqual(cells.cells.count, 2)
        let lines = cells.rects(of: NSRange(location: 0, length: text.lineRange(for: text.range(of: "rake")).length)).filter { $0.minX >= cells.cells[1].left }
        XCTAssertGreaterThan(lines.count, 1, "the sentence wraps")
        XCTAssertLessThanOrEqual(lines.map(\.maxX).max() ?? 999, 360)
        let pipe = text.range(of: "| rake").location
        XCTAssertLessThan((view.textStorage?.attribute(.font, at: pipe, effectiveRange: nil) as? NSFont)?.pointSize ?? 99, 1)
        let above = try XCTUnwrap(view.glyphRect(for: text.range(of: "rake"))), under = try XCTUnwrap(view.glyphRect(for: text.range(of: "hoe")))
        XCTAssertGreaterThan(under.minY - above.minY, cells.height)
    }

    /// Out of sight by its size, or clear and with its width given back: the
    /// pipe that opens a row keeps its height for the caret.
    private func isHidden(_ place: Int, in view: MacNoteTextView) -> Bool {
        guard let look = view.textStorage?.attributes(at: place, effectiveRange: nil), let font = look[.font] as? NSFont else { return false }
        if font.pointSize <= 1 { return true }
        let width = (view.string as NSString).substring(with: NSRange(location: place, length: 1)).size(withAttributes: [.font: font]).width
        return look[.foregroundColor] as? NSColor == .clear && abs(width + (look[.kern] as? CGFloat ?? 0)) < 0.5
    }

    /// The tables people and agents write, each drawn as a reader expects it.
    func testEveryTableShowsRight() throws {
        for sample in TableSample.written + TableSample.made(40, seed: 27) + TableSample.made(20, seed: 5, columns: 5...9) {
            let (view, _, text) = try opened(sample.note)
            let scroll = view.tableRow(at: text.range(of: "\n\n").location + 2)?.scroll
            let faults = sample.faults(width: max(360, scroll?.total ?? 0)) { place in
                self.isHidden(place, in: view)
            } lines: { words in
                // A table wider than the column shows the cell first.
                scroll?.reveal(EditorSyntax.column(at: words.location, in: text))
                return (view.cellBoxes(for: words) ?? view.glyphRect(for: words).map { [$0] } ?? [])
                    .filter { $0.width > 1 && $0.height > 1 }.map { $0.offsetBy(dx: scroll?.offset ?? 0, dy: 0) }
            }
            XCTAssertEqual(faults, [], "\(sample.name)\n\(sample.note)")
        }
    }

    /// Days, web links and tags read as pills, wider or narrower than what is
    /// written: the next column stands in line past them all, and a link's icon
    /// is inside its own column.
    func testAPillKeepsTheNextColumnInLine() throws {
        let (view, _, _) = try opened("Words\n\n| Seen | Bed |\n|---|---|\n| 2019-05-14 | one |\n| [[2019-05-15]] | two |\n| [Seeds](https://example.com/seeds) | three |\n| #garden | four |\n| soon | five |\n\nEnd\n\n| No. | Shop |\n|---|---|\n| 1 | [Bulbs](https://example.com/bulbs) |\n| 2 | market |\n")
        let left = { (words: String) in try XCTUnwrap(view.glyphRect(for: (view.string as NSString).range(of: words)), words).minX }
        let beds = try ["one", "two", "three", "four", "five"].map(left)
        XCTAssertLessThan((beds.max() ?? 999) - (beds.min() ?? 0), 1, "\(beds)")
        XCTAssertGreaterThanOrEqual(try left("Seeds") - (try left("soon")), MacMention.lead - 1, "the icon's room")
        XCTAssertEqual(try left("Bulbs") - (try left("market")), MacMention.lead, accuracy: 1, "in a later column too")
        for pill in ["2019-05-14", "2019-05-15", "Seeds", "#garden"] {
            let words = try XCTUnwrap(view.glyphRect(for: (view.string as NSString).range(of: pill)), pill)
            XCTAssertLessThan(words.maxX, beds[0], pill)
        }
    }

    func testAPointOnACellsWordsAnswersWithThem() throws {
        let (view, _, text) = try opened()
        for words in ["rake", "tomatoes", "hoe"] {
            let range = text.range(of: words), frame = try XCTUnwrap(view.glyphRect(for: range))
            let index = view.characterIndexForInsertion(at: NSPoint(x: frame.midX, y: frame.midY))
            XCTAssertTrue(index > range.location && index < NSMaxRange(range), "\(words): \(index) outside \(range)")
        }
        let link = NSRange(location: text.range(of: "|can]]").location + 1, length: 3), frame = try XCTUnwrap(view.glyphRect(for: link))
        XCTAssertEqual(view.attribute(.macLink, at: NSPoint(x: frame.midX, y: frame.midY)) as? String, "Watering can")
    }

    /// An agent's mark and the name on a line it wrote stand by these boxes.
    func testARowsWordsHaveTheirBoxesInTheCells() throws {
        let (view, _, text) = try opened()
        for name in ["Use it when", "rake", "hoe"] {
            let words = text.range(of: name), boxes = view.wordBoxes(for: text.lineRange(for: words))
            let frame = try XCTUnwrap(view.glyphRect(for: words))
            XCTAssertTrue(boxes.contains { $0.midY > frame.minY && $0.midY < frame.maxY && $0.intersects(frame) }, "\(name): \(boxes) miss \(frame)")
        }
        XCTAssertEqual(view.tableCells(at: text.range(of: "| rake").location)?.hasWords, true, "a mark can stand on it")
        let rake = view.wordBoxes(for: text.lineRange(for: text.range(of: "rake")))
        let under = try XCTUnwrap(view.wordBoxes(for: text.lineRange(for: text.range(of: "tomatoes"))).first)
        XCTAssertGreaterThan(rake.count, 2, "a box for each line the sentence wraps on")
        XCTAssertLessThan(rake.map(\.maxY).max() ?? 999, under.minY, "all of them above the next row's")
        XCTAssertEqual(view.wordBoxes(for: text.range(of: "Tools.\n")).count, 1, "a plain line has one")
    }

    func testAKeyRestylesOneRow() throws {
        let (view, styler, text) = try opened()
        let storage = try XCTUnwrap(view.textStorage)
        let place = text.range(of: "for a plain").location + 3
        view.setSelectedRange(NSRange(location: place, length: 0))
        styler.moveCaret(to: place, in: storage)
        XCTAssertNil(row(view, "rake")?.cells, "the caret's row shows its Markdown")
        let others = try XCTUnwrap(row(view, "hoe"))
        // Through the view, as a key comes: TextKit may then name the whole row as edited.
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual((view.string as NSString).substring(with: NSRange(location: place, length: 1)), "x")
        XCTAssertTrue(row(view, "hoe") === others, "a row far from the key was styled again")
    }

    /// Nothing under a row moves as the caret comes, types and goes: its
    /// Markdown keeps the room its cells had.
    func testTheRowsUnderTheCaretsRowStay() throws {
        for name in ["Use it when", "rake", "tomatoes", "hoe"] {
            let (view, styler, text) = try opened()
            let storage = try XCTUnwrap(view.textStorage), page = try XCTUnwrap(view.textLayoutManager)
            let foot = { () throws -> CGFloat in
                page.ensureLayout(for: page.documentRange)
                return try XCTUnwrap(view.glyphRect(for: (view.string as NSString).range(of: "Under it"))).minY
            }
            let before = try foot(), place = text.range(of: name).location
            styler.moveCaret(to: place, in: storage)
            XCTAssertNil(row(view, name)?.cells, "\(name): the caret's row shows its Markdown")
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): the caret came")
            storage.replaceCharacters(in: NSRange(location: place, length: 0), with: " ")
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): a key")
            storage.replaceCharacters(in: NSRange(location: place, length: 1), with: "")
            styler.moveCaret(to: storage.length, in: storage)
            XCTAssertEqual(try foot(), before, accuracy: 0.05, "\(name): the caret went")
        }
    }

    /// With more columns than the page holds, the table scrolls: its rows keep
    /// their cells, and no pipe comes back.
    func testATableGivenTooManyColumnsScrolls() throws {
        let (view, styler, text) = try opened()
        let storage = try XCTUnwrap(view.textStorage)
        styler.moveCaret(to: storage.length, in: storage)
        let header = "| Tool | Use it when |\n|---|---|\n"
        storage.replaceCharacters(in: text.range(of: header), with: "|" + String(repeating: " column |", count: 14) + "\n|" + String(repeating: "---|", count: 14) + "\n")
        styler.styleTail(through: storage.length)
        for name in ["rake", "tomatoes", "hoe"] {
            let styled = try XCTUnwrap(row(view, name))
            XCTAssertNotNil(styled.cells, "\(name): its words left their columns")
            XCTAssertGreaterThan(styled.scroll?.farthest ?? 0, 0, "\(name): nothing to scroll")
        }
    }

    /// What Find lays over a row's words reaches the cells they are drawn in.
    func testAWashReachesTheCells() throws {
        let (view, _, text) = try opened()
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        let words = text.range(of: "tomatoes")
        let start = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: words.location))
        let end = try XCTUnwrap(content.location(start, offsetBy: words.length))
        layout.addRenderingAttribute(.backgroundColor, value: NSColor.red, for: try XCTUnwrap(NSTextRange(location: start, end: end)))
        let line = try XCTUnwrap(layout.textLayoutFragment(for: start) as? MacMarkerFragment)
        let lent = try XCTUnwrap(line.cells).lent(to: line).filter { $0.attributes[.backgroundColor] != nil }
        XCTAssertEqual(lent.map(\.range), [NSRange(location: words.location - text.lineRange(for: words).location, length: words.length)])
    }

    // MARK: Speed

    private var long: String {
        "| Plant | What it needs | Seen |\n|---|---|---|\n" + (0..<600).map { "| plant \($0) | \(words) \($0) | bed |\n" }.joined() + "\nThe end\n"
    }

    /// A key that moves the columns styles the rows on screen now and the
    /// ones under it after, all of them in the end.
    func testRowsUnderTheScreenFollowAColumnThatMoved() throws {
        let (view, styler, _) = try opened(long)
        styler.styleTail(through: .max)
        styler.screenEnd = { 3_000 }
        let storage = try XCTUnwrap(view.textStorage)
        let last = try XCTUnwrap(row(view, "plant 599 ")?.cells), old = try XCTUnwrap(last.cells.first).width
        let began = DispatchTime.now().uptimeNanoseconds
        storage.replaceCharacters(in: NSRange(location: (view.string as NSString).range(of: "plant 3 ").location, length: 0), with: "Rhododendrons")
        let spent = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        print("long_table_column_ms \(spent)")
        XCTAssertLessThan(spent, 50)
        XCTAssertTrue(row(view, "plant 599 ")?.cells === last, "a row far under the screen waits")
        let wide = try XCTUnwrap(row(view, "plant 0 ")?.cells?.cells.first).width
        XCTAssertGreaterThan(wide, old, "the column moved")
        styler.styleTail(through: storage.length)
        XCTAssertEqual(row(view, "plant 599 ")?.cells?.cells.first?.width, wide, "its rows share their columns")
    }

    /// Typing in a table of 600 rows: styling a key stays far inside its 16 ms.
    func testTypingInALongTableKeepsUp() throws {
        let (view, styler, _) = try opened(long)
        styler.styleTail(through: .max)
        let storage = try XCTUnwrap(view.textStorage)
        var place = (view.string as NSString).range(of: "for a plain").location + 3
        styler.moveCaret(to: place, in: storage)
        var keys: [Double] = []
        for _ in 0..<30 {
            let began = DispatchTime.now().uptimeNanoseconds
            storage.replaceCharacters(in: NSRange(location: place, length: 0), with: "x")
            keys.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
            place += 1
        }
        let median = keys.sorted()[keys.count / 2]
        print("long_table_key_ms \(median)")
        XCTAssertLessThan(median, 8.3)
    }
}
