#if canImport(UIKit)
import UIKit
typealias HostLayout = EditorLayout
typealias TextHost = UITextView
#else
import AppKit
typealias HostLayout = MacEditorLayout
typealias TextHost = NSTextView
#endif

/// Sets styled paragraphs away from the page, with the text system the page
/// itself draws with, so they come out as they do on it.
final class ParagraphSetter {
    let content = NSTextContentStorage()
    let layout = NSTextLayoutManager()
    private let container = NSTextContainer(size: .zero)
    /// The page's own fragments: a card that opens the note keeps its room.
    private let fragments = HostLayout()

    init() {
        layout.delegate = fragments
        content.addTextLayoutManager(layout)
        layout.textContainer = container
    }

    func set(_ text: NSAttributedString, width: CGFloat, padding: CGFloat) {
        container.size = CGSize(width: width, height: 0)
        container.lineFragmentPadding = padding
        content.attributedString = text
        layout.ensureLayout(for: content.documentRange)
    }

    /// The paragraphs of `text` set at `width`, until the setter is asked again.
    /// `host` lends what they draw its pictures and appearance.
    func lines(of text: NSAttributedString, width: CGFloat, host: TextHost? = nil) -> [NSTextLayoutFragment] {
        fragments.host = host
        set(text, width: width, padding: 0)
        var lines: [NSTextLayoutFragment] = []
        layout.enumerateTextLayoutFragments(from: content.documentRange.location, options: []) { lines.append($0); return true }
        return lines
    }
}

/// The cells of a table row whose words wrap inside their columns. TextKit
/// sets a paragraph in one column, so the row's own line folds away
/// (each app's styler) and its fragment draws these in the room kept
/// above it. The text stays the note's Markdown: a touch on a cell's words
/// answers with their place in it.
final class TableCells: NSObject {
    struct Cell {
        /// The words as the note styles them, their hidden syntax included.
        let text: NSAttributedString
        /// Where they stand in the row's paragraph.
        let range: NSRange
        /// From the text column's left edge.
        let left: CGFloat
        let width: CGFloat
    }

    let cells: [Cell]
    /// The tallest cell's words.
    let height: CGFloat

    /// Sets one cell at a time, as the page itself sets its paragraphs. Only
    /// heights are kept: a long table holds no text system for each cell.
    private static let page = ParagraphSetter()

    /// `least` is one line of text, for a row with no words.
    init(_ cells: [Cell], least: CGFloat) {
        self.cells = cells
        height = cells.reduce(least) { tallest, cell in
            guard cell.text.length > 0 else { return tallest }
            return max(tallest, Self.page.lines(of: cell.text, width: cell.width).map(\.layoutFragmentFrame.maxY).max() ?? 0)
        }.rounded(.up)
    }

    /// Where the words of `cell` stand in its row, the spaces around them
    /// left out; an empty cell's place is after its first space. `row` is
    /// where the row starts in `text`.
    static func words(of cell: NSRange, in text: NSString, from row: Int) -> NSRange {
        let blank = CharacterSet(charactersIn: " \t"), own = NSRange(location: row + cell.location, length: cell.length)
        let first = text.rangeOfCharacter(from: blank.inverted, range: own)
        guard first.location != NSNotFound else { return NSRange(location: cell.location + min(1, cell.length), length: 0) }
        let last = text.rangeOfCharacter(from: blank.inverted, options: .backwards, range: own)
        return NSRange(location: first.location - row, length: NSMaxRange(last) - first.location)
    }

    /// `origin` is the text column's left edge at the cells' top.
    func draw(at origin: CGPoint, host: TextHost?, in context: CGContext) {
        for cell in cells where cell.text.length > 0 {
            context.saveGState()
            // A picture wider than its column stays in it; a tag's pill reaches a little out.
            context.clip(to: CGRect(x: origin.x + cell.left - Tokens.space2, y: origin.y - Tokens.space2, width: cell.width + 2 * Tokens.space2, height: height + 2 * Tokens.space2))
            for fragment in Self.page.lines(of: cell.text, width: cell.width, host: host) {
                let frame = fragment.layoutFragmentFrame
                fragment.draw(at: CGPoint(x: origin.x + cell.left + frame.minX, y: origin.y + frame.minY), in: context)
            }
            context.restoreGState()
        }
    }

    /// The place in the row's paragraph nearest to `point`, from the cells' top-left.
    func offset(at point: CGPoint) -> Int? {
        let away = { (cell: Cell) in max(cell.left - point.x, point.x - cell.left - cell.width, 0) }
        guard let cell = cells.min(by: { away($0) < away($1) }) else { return nil }
        let rows = cell.text.length > 0 ? Self.rows(of: cell) : []
        guard let row = rows.first(where: { point.y < $0.bounds.maxY }) ?? rows.last else { return cell.range.location }
        var nearest = (offset: row.characters.location, distance: CGFloat.infinity)
        // A wrapped row's end is the next one's start.
        let end = row.characters.upperBound - (row.characters.upperBound < cell.text.length ? 1 : 0)
        for offset in row.characters.location...max(row.characters.location, end) {
            let letter = cell.left + row.x(offset), distance = abs(letter - point.x)
            // Hidden syntax takes no room, so several places share a spot: the
            // one beside the letter under the finger.
            if distance < nearest.distance - 0.5 || distance < nearest.distance + 0.5 && point.x >= letter { nearest = (offset, distance) }
        }
        return cell.range.location + nearest.offset
    }

    /// Where the words in `range` of the row's paragraph stand, a frame for
    /// each line of a cell, from the cells' top-left.
    func rects(of range: NSRange) -> [CGRect] {
        cells.flatMap { cell -> [CGRect] in
            let inside = NSIntersectionRange(range, cell.range)
            guard inside.length > 0 else { return [] }
            let local = NSRange(location: inside.location - cell.range.location, length: inside.length)
            return Self.rows(of: cell).compactMap { row in
                let words = NSIntersectionRange(local, row.characters)
                guard words.length > 0 else { return nil }
                let start = row.x(words.location), end = min(row.x(NSMaxRange(words)), cell.width)
                guard end - start > 0.5 else { return nil }
                return CGRect(x: cell.left + start, y: row.bounds.minY, width: end - start, height: row.bounds.height)
            }
        }
    }

    private struct Row {
        let line: NSTextLineFragment
        /// From the cell's top-left.
        let bounds: CGRect
        var characters: NSRange { line.characterRange }

        func x(_ offset: Int) -> CGFloat { bounds.minX + line.locationForCharacter(at: offset).x }
    }

    private static func rows(of cell: Cell) -> [Row] {
        page.lines(of: cell.text, width: cell.width).flatMap { fragment in
            let origin = fragment.layoutFragmentFrame.origin
            return fragment.textLineFragments.map { Row(line: $0, bounds: $0.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)) }
        }
    }
}
