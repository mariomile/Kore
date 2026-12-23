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
    | [[Watering can|can]] | the **tomatoes** by the wall look tired, then \(words) |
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
        let name = try XCTUnwrap(rects(h, "rake").first), under = try XCTUnwrap(rects(h, "Watering can|can").last)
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
        let can = try XCTUnwrap(rects(h, NSRange(location: row + 17, length: 3)).first)
        XCTAssertEqual(h.coordinator.link(at: CGPoint(x: can.midX, y: can.midY), in: h.view), "Watering can")
    }

    func testASelectionLightsWholeRows() throws {
        let h = opened()
        defer { h.tearDown() }
        let text = h.text as NSString, first = text.range(of: "| Tool"), last = text.range(of: "Under the")
        let lit = rects(h, NSRange(location: first.location, length: NSMaxRange(last) - first.location))
        for words in ["Tool", "rake", "Watering can|can", "hoe"] {
            let cell = try XCTUnwrap(rects(h, words).first)
            XCTAssertTrue(lit.contains { $0.contains(CGPoint(x: cell.midX, y: cell.midY)) && $0.width > h.coordinator.styler.contentWidth - 2 }, "\(words) is not lit")
        }
    }

    // MARK: Speed

    private static let long = "| Plant | What it needs | Seen |\n|---|---|---|\n"
        + (0..<600).map { "| plant \($0) | \(words) \($0) | [[Page \($0)|bed]] |\n" }.joined() + "\nThe end\n"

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
        while offset < text.length {
            let line = text.lineRange(for: NSRange(location: offset, length: 0))
            if layout.advance(text, line, active: false, width: 350, pad: 12, measure: { raw, _ in measured += 1; return CGFloat(raw.count) * 8 }) { rows += 1 }
            offset = NSMaxRange(line)
        }
        XCTAssertEqual(rows, 602)
        XCTAssertLessThanOrEqual(measured, 601 * 3 + 3, "each cell once, and each column's longest word")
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
    private func layout(_ text: String, width: CGFloat = 350) -> EditorSyntax.TableLayout {
        var layout = EditorSyntax.TableLayout()
        let text = text as NSString
        XCTAssertTrue(layout.advance(text, text.lineRange(for: NSRange(location: 0, length: 0)), active: false, width: width, pad: 12) { raw, _ in
            CGFloat(EditorSyntax.cellWords(raw.trimmingCharacters(in: .whitespaces)).count) * 8
        })
        return layout
    }

    private let sentence = "a sentence of plain words that goes on for much longer than a phone is wide"

    func testAShortColumnKeepsItsWordsAndTheLongOneTakesTheRest() {
        let table = layout("| Name | Use |\n|---|---|\n| tea | \(sentence) |")
        XCTAssertTrue(table.wraps)
        XCTAssertEqual(table.edges, [0, 56, 350])
        XCTAssertEqual(table.widths, [32, 270])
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

    func testTooManyColumnsKeepTheirPipes() {
        let table = layout("|" + String(repeating: "word word|", count: 12) + "\n|" + String(repeating: "---|", count: 12))
        XCTAssertTrue(table.edges.isEmpty)
        XCTAssertFalse(table.wraps)
    }

    /// Typing measures its own row, and moves the others only when a column moved.
    func testAnEditMeasuresItsRowAlone() {
        var text = "| Name | Use |\n|---|---|\n| tea | \(sentence) |\n| cup | none |\n" as NSString
        var table = layout(text as String), measured = 0
        for (old, new, change) in [("wide", "wider", EditorSyntax.TableLayout.Change.words), ("cup", "a cup and a saucer", .columns), ("none |", "none |\n| tray | one |", .elsewhere)] {
            let place = text.range(of: old)
            text = text.replacingCharacters(in: place, with: new) as NSString
            let lines = text.paragraphRange(for: NSRange(location: place.location, length: (new as NSString).length))
            measured = 0
            let found = table.edit(text, lines, delta: (new as NSString).length - place.length, width: 350, pad: 12) { raw, _ in
                measured += 1
                return CGFloat(EditorSyntax.cellWords(raw.trimmingCharacters(in: .whitespaces)).count) * 8
            }
            XCTAssertEqual(found, change, new)
            XCTAssertLessThanOrEqual(measured, 4, "two cells, and each column's longest word")
            guard change != .elsewhere else { continue }
            let fresh = layout(text as String)
            XCTAssertEqual(table.edges, fresh.edges, new)
            XCTAssertEqual(table.rows, fresh.rows, new)
        }
    }
}
