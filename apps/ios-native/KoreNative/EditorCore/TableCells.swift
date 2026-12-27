#if canImport(UIKit)
import UIKit
typealias HostLayout = EditorLayout
typealias TextHost = UITextView
typealias HostFont = UIFont
#else
import AppKit
typealias HostLayout = MacEditorLayout
typealias TextHost = NSTextView
typealias HostFont = NSFont
#endif

/// Sets styled paragraphs away from the page, with the text system the page
/// itself draws with, so they come out as they do on it.
final class ParagraphSetter {
    private let content = NSTextContentStorage()
    private let layout = NSTextLayoutManager()
    private let container = NSTextContainer(size: .zero)
    /// The page's own fragments: a card that opens the note keeps its room.
    private let fragments = HostLayout()

    init() {
        layout.delegate = fragments
        content.addTextLayoutManager(layout)
        layout.textContainer = container
    }

    /// The paragraphs of `text` set at `width`, each with where it starts,
    /// until the setter is asked again. `host` lends what they draw its
    /// pictures and appearance.
    func paragraphs(of text: NSAttributedString, width: CGFloat, padding: CGFloat = 0, host: TextHost? = nil) -> [(start: Int, fragment: NSTextLayoutFragment)] {
        fragments.host = host
        container.size = CGSize(width: width, height: 0)
        container.lineFragmentPadding = padding
        content.attributedString = text
        layout.ensureLayout(for: content.documentRange)
        var found: [(Int, NSTextLayoutFragment)] = []
        layout.enumerateTextLayoutFragments(from: content.documentRange.location, options: []) { fragment in
            found.append((content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location), fragment))
            return true
        }
        return found
    }
}

/// The height a table row's words took as cells. Its Markdown keeps that room
/// while the caret is in it, so the rows under it stay where they are.
struct TableRowRoom {
    let height: CGFloat
    /// What it was measured for: in another column or text size it says nothing.
    let column: CGFloat
    let textSize: CGFloat

    /// The rooms of the rows in `range`, by where each row starts, as `room`
    /// reads them off the attribute `key`: asked before the lines lose it.
    /// `text` is the characters of `styled`, taken once: asked of a text
    /// storage they are a copy of the whole note.
    static func kept(in range: NSRange, of styled: NSAttributedString, _ text: NSString, key: NSAttributedString.Key, column: CGFloat, textSize: CGFloat,
                     room: (Any) -> TableRowRoom?) -> [Int: TableRowRoom] {
        var kept: [Int: TableRowRoom] = [:]
        styled.enumerateAttribute(key, in: range) { value, run, _ in
            guard let found = value.flatMap(room), found.column == column, found.textSize == textSize else { return }
            // What is typed before the row's first letter wears the row above's: the row's own comes last.
            kept[text.paragraphRange(for: run).location] = found
        }
        return kept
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

    /// The `cells` of the row `content` of `styled`, whose characters are
    /// `text`, as they are styled now, in the columns of `table`. `least` is one line of text, for a row with no
    /// words; `prepare` makes a cell's words, at a range of the row, a
    /// paragraph of their own.
    init(_ cells: [NSRange], of content: NSRange, in styled: NSAttributedString, _ text: NSString, table: EditorSyntax.TableLayout, least: CGFloat,
         prepare: (_ words: NSMutableAttributedString, _ range: NSRange) -> Void) {
        self.cells = zip(cells, zip(table.edges, table.widths)).enumerated().map { index, cell in
            let (cell, column) = cell
            let placed = EditorSyntax.words(ofCell: NSRange(location: content.location + cell.location, length: cell.length), in: text)
            let range = NSRange(location: placed.location - content.location, length: placed.length)
            let words = NSMutableAttributedString(attributedString: styled.attributedSubstring(from: placed))
            prepare(words, range)
            Self.breakLines(of: words)
            Self.hang(words, from: index < table.sides.count ? table.sides[index] : .leading)
            return Cell(text: words, range: range, left: column.0 + table.pad, width: column.1)
        }
        height = self.cells.reduce(least) { tallest, cell in
            guard cell.text.length > 0 else { return tallest }
            return max(tallest, Self.page.paragraphs(of: cell.text, width: cell.width).map(\.fragment.layoutFragmentFrame.maxY).max() ?? 0)
        }.rounded(.up)
    }

    /// Each `<br>` as the new line it asks for. It keeps its letters' places,
    /// so a touch or a selection on the words after it still finds them.
    private static func breakLines(of words: NSMutableAttributedString) {
        for found in EditorSyntax.breaks(in: Array(words.string.utf16)[...]) {
            let start = NSRange(location: found.lowerBound, length: found.count - 1)
            words.replaceCharacters(in: NSRange(found), with: String(repeating: "\u{200B}", count: start.length) + "\u{2028}")
            words.addAttribute(.kern, value: 0, range: start)
        }
    }

    private static func hang(_ words: NSMutableAttributedString, from side: EditorSyntax.ColumnSide) {
        guard side != .leading, words.length > 0,
              let style = (words.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        style.alignment = side == .center ? .center : .right
        words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
    }

    /// What is left of `room` under the row's Markdown, set as the one
    /// paragraph it is while the caret is in it.
    static func spare(in room: TableRowRoom, under markdown: NSAttributedString, style: NSParagraphStyle) -> CGFloat {
        let alone = style.mutableCopy() as! NSMutableParagraphStyle
        alone.paragraphSpacingBefore = 0
        alone.paragraphSpacing = 0
        let row = NSMutableAttributedString(attributedString: markdown)
        row.addAttribute(.paragraphStyle, value: alone, range: NSRange(location: 0, length: row.length))
        return max(0, room.height - (page.paragraphs(of: row, width: room.column).map(\.fragment.layoutFragmentFrame.maxY).max() ?? 0))
    }

    /// How far a tag's pill reaches out of its words.
    private static let overhang: CGFloat = 8

    /// What the page lays over `row`'s words for now (Focus mode's muted ink,
    /// Find's matches) and where, from the row's start: it knows only the
    /// folded line.
    func lent(to row: NSTextLayoutFragment) -> [(range: NSRange, attributes: [NSAttributedString.Key: Any])] {
        guard let layout = row.textLayoutManager, let content = layout.textContentManager else { return [] }
        let start = row.rangeInElement.location
        let length = content.offset(from: start, to: row.rangeInElement.endLocation)
        var lent: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] = []
        layout.enumerateRenderingAttributes(from: start, reverse: false) { _, attributes, range in
            let from = max(0, content.offset(from: start, to: range.location))
            let to = min(length, content.offset(from: start, to: range.endLocation))
            if from < to, !attributes.isEmpty { lent.append((NSRange(location: from, length: to - from), attributes)) }
            return to < length
        }
        return lent
    }

    /// `origin` is the text column's left edge at the cells' top; `lent`,
    /// what the page lays over the words for now.
    func draw(at origin: CGPoint, lent: [(range: NSRange, attributes: [NSAttributedString.Key: Any])], host: TextHost?, in context: CGContext) {
        for cell in cells where cell.text.length > 0 {
            context.saveGState()
            // A picture wider than its column stays in it; a tag's pill reaches a little out.
            context.clip(to: CGRect(x: origin.x + cell.left, y: origin.y, width: cell.width, height: height).insetBy(dx: -Self.overhang, dy: -Self.overhang))
            var text = cell.text
            for (range, attributes) in lent {
                let inside = NSIntersectionRange(range, cell.range)
                guard inside.length > 0 else { continue }
                let laid = NSMutableAttributedString(attributedString: text)
                laid.addAttributes(attributes, range: NSRange(location: inside.location - cell.range.location, length: inside.length))
                text = laid
            }
            for (_, fragment) in Self.page.paragraphs(of: text, width: cell.width, host: host) {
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
        var end = row.characters.upperBound - (row.characters.upperBound < cell.text.length ? 1 : 0)
        // And no place is inside the `<br>` that ended it.
        let letters = cell.text.string as NSString
        if end < letters.length, letters.character(at: end) == 0x2028 {
            while end > row.characters.location, letters.character(at: end - 1) == 0x200B { end -= 1 }
        }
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
    func rects(of range: NSRange) -> [CGRect] { frames(of: range) { ($0.bounds.minY, $0.bounds.height) } }

    /// The same, each frame as tall as the letters, without the line's leading.
    /// Kept: an agent's marks ask for the same words at every frame of a scroll.
    func letterRects(of range: NSRange) -> [CGRect] {
        if let letterFrames, letterFrames.range == range { return letterFrames.frames }
        let found = frames(of: range, \.letters)
        letterFrames = (range, found)
        return found
    }

    private var letterFrames: (range: NSRange, frames: [CGRect])?

    /// Whether any cell has a letter to see: a row can have none.
    var hasWords: Bool { cells.contains { $0.text.shownFont(in: NSRange(location: 0, length: $0.text.length)) != nil } }

    private func frames(of range: NSRange, _ reach: (Row) -> (top: CGFloat, height: CGFloat)) -> [CGRect] {
        cells.flatMap { cell -> [CGRect] in
            let inside = NSIntersectionRange(range, cell.range)
            guard inside.length > 0 else { return [] }
            let local = NSRange(location: inside.location - cell.range.location, length: inside.length)
            return Self.rows(of: cell).compactMap { row in
                let words = NSIntersectionRange(local, row.characters)
                guard words.length > 0 else { return nil }
                let start = row.x(words.location), end = min(row.x(NSMaxRange(words)), cell.width)
                guard end - start > 0.5 else { return nil }
                let (top, height) = reach(row)
                return CGRect(x: cell.left + start, y: top, width: end - start, height: height)
            }
        }
    }

    /// What is drawn at `point`, from the cells' top-left, and the point in it.
    func fragment(at point: CGPoint) -> (fragment: NSTextLayoutFragment, point: CGPoint)? {
        guard let cell = cells.first(where: { point.x >= $0.left && point.x < $0.left + $0.width }), cell.text.length > 0 else { return nil }
        let inside = CGPoint(x: point.x - cell.left, y: point.y)
        return Self.page.paragraphs(of: cell.text, width: cell.width).map(\.fragment).first { $0.layoutFragmentFrame.contains(inside) }
            .map { ($0, CGPoint(x: inside.x - $0.layoutFragmentFrame.minX, y: inside.y - $0.layoutFragmentFrame.minY)) }
    }

    private struct Row {
        let line: NSTextLineFragment
        /// From the cell's top-left.
        let bounds: CGRect
        var characters: NSRange { line.characterRange }

        /// Where its letters start and how tall they are; the line's own box without any.
        var letters: (top: CGFloat, height: CGFloat) {
            guard let font = line.attributedString.shownFont(in: characters) else { return (bounds.minY, bounds.height) }
            return (bounds.minY + line.glyphOrigin.y - font.ascender, font.ascender - font.descender)
        }

        func x(_ offset: Int) -> CGFloat { bounds.minX + line.locationForCharacter(at: offset).x }
    }

    private static func rows(of cell: Cell) -> [Row] {
        page.paragraphs(of: cell.text, width: cell.width).flatMap { _, fragment in
            let origin = fragment.layoutFragmentFrame.origin
            return fragment.textLineFragments.map { Row(line: $0, bounds: $0.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)) }
        }
    }
}

extension NSAttributedString {
    /// The largest font in `range` that shows; nil when hidden syntax or a
    /// fold makes every letter too small to see.
    func shownFont(in range: NSRange) -> HostFont? {
        var font: HostFont?
        enumerateAttribute(.font, in: range) { value, _, _ in
            if let value = value as? HostFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        return font
    }
}

/// How wide words read on one line, added up from their letters: each letter
/// is measured once, so a long table costs little more than reading it.
final class LetterWidths {
    private let faces: [[NSAttributedString.Key: Any]]
    /// Both weights, by letter; under zero where it is not measured yet.
    private var known: [[CGFloat]]

    init(regular: HostFont, heavy: HostFont, tracking: CGFloat) {
        faces = [regular, heavy].map { [.font: $0, .kern: tracking] }
        known = Array(repeating: Array(repeating: -1, count: Self.simple), count: 2)
    }

    /// Under it, letters stand one beside the other: Latin, Greek and
    /// Cyrillic. Past it a letter may join its neighbour or change its shape.
    private static let simple = 0x530

    /// Nil for words with letters that are not simple ones, or marks set over them.
    func width(of words: ArraySlice<unichar>, heavy: Bool) -> CGFloat? {
        let face = heavy ? 1 : 0
        var width: CGFloat = 0
        var start = words.startIndex, end = words.endIndex
        while start < end, words[start] == 32 || words[start] == 9 { start += 1 }
        while end > start, words[end - 1] == 32 || words[end - 1] == 9 { end -= 1 }
        for letter in words[start..<end] {
            guard let place = Self.place(of: letter) else { return nil }
            if known[face][place] < 0 { known[face][place] = (String(utf16CodeUnits: [letter], count: 1) as NSString).size(withAttributes: faces[face]).width }
            width += known[face][place]
        }
        return width.rounded(.up)
    }

    /// Where `letter` is kept: the dashes and curly quotes of prose take the
    /// places of the marks set over letters, which are never kept.
    private static func place(of letter: unichar) -> Int? {
        switch letter {
        case 0x300..<0x370, 0x483..<0x48A: nil
        case 0x2010..<0x2028: Int(letter) - 0x2010 + 0x300
        default: letter >= 32 && letter < simple ? Int(letter) : nil
        }
    }
}
