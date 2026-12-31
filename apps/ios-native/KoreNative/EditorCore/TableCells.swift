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

/// The table rows of a stretch of the note as they are drawn, by where each
/// row starts: asked before the lines lose their look to be styled again.
struct DrawnRows {
    private(set) var tables: [Int: EditorSyntax.DrawnTable] = [:]

    init() {}

    /// `row` reads one off the attribute `key`, nil for no table's. `text` is
    /// the characters of `styled`, taken once: asked of a text storage they
    /// are a copy of the whole note.
    init(in range: NSRange, of styled: NSAttributedString, _ text: NSString, key: NSAttributedString.Key, row: (Any) -> EditorSyntax.DrawnTable?) {
        styled.enumerateAttribute(key, in: range) { value, run, _ in
            guard let found = value.flatMap(row) else { return }
            // What is typed before the row's first letter wears the row above's: the row's own comes last.
            tables[text.paragraphRange(for: run).location] = found
        }
    }
}

/// The cells of a table row whose words wrap inside their columns. TextKit
/// sets a paragraph in one column, so the row's own line folds away
/// (each app's styler) and its fragment draws these in the room kept
/// above it. The text stays the note's Markdown: a touch on a cell's words
/// answers with their place in it, and the caret and the selection stand on
/// the words drawn here.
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

    /// A column's room for words, from the text column's left edge.
    struct Column {
        let left: CGFloat
        let width: CGFloat
        let side: EditorSyntax.ColumnSide
    }

    let cells: [Cell]
    /// The table's columns: a row can have fewer cells.
    private let columns: [Column]
    /// Where the row's last cell ends, at its closing pipe.
    private let end: Int
    /// In a row with fewer cells than the table, the place past its closing pipe.
    private let next: Int?
    /// One line of the row's words, for a caret in a cell that has none.
    private let line: NSAttributedString
    /// How far its table is scrolled, when it is wider than the page. The
    /// cells stand in the whole table; what is asked and answered here is
    /// where they show on the page.
    let scroll: TableScroll?
    /// The tallest cell's words.
    let height: CGFloat
    private let least: CGFloat

    /// Sets one cell at a time, as the page itself sets its paragraphs. Only
    /// heights are kept: a long table holds no text system for each cell.
    private static let page = ParagraphSetter()

    /// The `cells` of the row `content` of `styled`, whose characters are
    /// `text`, as they are styled now, in the columns of `table`. `least` is
    /// one line of text, for a row with no words; `prepare` makes a cell's
    /// words, at a range of the row, a paragraph of their own. The spaces
    /// typed up to `caret` show.
    convenience init(_ cells: [NSRange], of content: NSRange, in styled: NSAttributedString, _ text: NSString, table: EditorSyntax.TableLayout, caret: Int? = nil,
                     least: CGFloat, prepare: (_ words: NSMutableAttributedString, _ range: NSRange) -> Void) {
        let columns = zip(table.edges, table.widths).enumerated().map { index, column in
            Column(left: column.0 + table.pad, width: column.1, side: index < table.sides.count ? table.sides[index] : .leading)
        }
        self.init(cells, of: content, in: styled, text, columns: columns, scroll: table.scroll, caret: caret, least: least, prepare: prepare)
    }

    /// The row with the words being composed in it. The page keeps its look
    /// until they are committed: `copy` is the row's words styled again, at
    /// `content` of `page`, for the cells alone, with what the input method
    /// marks the words `edited` with.
    func composing(_ copy: NSMutableAttributedString, at content: NSRange, in line: NSRange, of page: NSMutableAttributedString, edited: NSRange,
                   prepare: (_ words: NSMutableAttributedString, _ range: NSRange) -> Void) -> TableCells {
        page.enumerateAttributes(in: NSIntersectionRange(edited, content)) { attributes, run, _ in
            let marks = attributes.filter { [.underlineStyle, .underlineColor, .backgroundColor].contains($0.key) }
            copy.addAttributes(marks, range: NSRange(location: run.location - content.location, length: run.length))
        }
        let words = copy.string
        let row = TableCells(EditorSyntax.tableCells(words).cells, of: NSRange(location: 0, length: content.length), in: copy, words as NSString, columns: columns,
                             scroll: scroll, caret: NSMaxRange(edited) - content.location, least: least, prepare: prepare)
        // A line more in a cell takes its room from the page at once.
        if row.height != height, let style = (page.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            style.paragraphSpacingBefore += row.height - height
            page.addAttribute(.paragraphStyle, value: style, range: line)
        }
        return row
    }

    private init(_ cells: [NSRange], of content: NSRange, in styled: NSAttributedString, _ text: NSString, columns: [Column], scroll: TableScroll?, caret: Int?,
                 least: CGFloat, prepare: (_ words: NSMutableAttributedString, _ range: NSRange) -> Void) {
        (self.columns, self.scroll, self.least) = (columns, scroll, least)
        let end = cells.last.map(NSMaxRange) ?? 0
        self.end = end
        next = cells.count < columns.count && end < content.length && text.character(at: content.location + end) == 124 ? end + 1 : nil
        self.cells = zip(cells, columns).map { cell, column in
            let placed = EditorSyntax.words(ofCell: NSRange(location: content.location + cell.location, length: cell.length), in: text, caret: caret)
            let range = NSRange(location: placed.location - content.location, length: placed.length)
            let words = NSMutableAttributedString(attributedString: styled.attributedSubstring(from: placed))
            prepare(words, range)
            Self.breakLines(of: words)
            Self.hang(words, from: column.side)
            return Cell(text: words, range: range, left: column.left, width: column.width)
        }
        let face = content.length > 0 ? styled.attribute(.font, at: content.location, effectiveRange: nil) : nil
        let line = NSMutableAttributedString(string: "x", attributes: face.map { [.font: $0] } ?? [:])
        prepare(line, NSRange(location: NSNotFound, length: 0))
        self.line = line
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

    /// How far a tag's pill reaches out of its words.
    static let overhang: CGFloat = 8

    /// What the page lays over some of the row's words for now.
    typealias Lent = (range: NSRange, attributes: [NSAttributedString.Key: Any])

    /// What the page lays over `row`'s words for now (Focus mode's muted ink,
    /// Find's matches) and where, from the row's start: it knows only the
    /// folded line.
    func lent(to row: NSTextLayoutFragment) -> [Lent] {
        guard let layout = row.textLayoutManager, let content = layout.textContentManager else { return [] }
        let start = row.rangeInElement.location
        let length = content.offset(from: start, to: row.rangeInElement.endLocation)
        var lent: [Lent] = []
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
    func draw(at origin: CGPoint, lent: [Lent], host: TextHost?, in context: CGContext) {
        context.saveGState()
        var left = origin.x
        if let scroll {
            context.clip(to: CGRect(x: origin.x, y: origin.y - Self.overhang, width: scroll.width, height: height + 2 * Self.overhang))
            left -= scroll.offset
        }
        for cell in cells { draw(cell, at: CGPoint(x: left + cell.left, y: origin.y), lent: lent, host: host, in: context) }
        context.restoreGState()
    }

    /// Draws one cell, its top-left at `corner`.
    func draw(_ cell: Cell, at corner: CGPoint, lent: [Lent], host: TextHost?, in context: CGContext) {
        guard cell.text.length > 0 else { return }
        context.saveGState()
        // A picture wider than its column stays in it; a tag's pill reaches a little out.
        context.clip(to: CGRect(origin: corner, size: CGSize(width: cell.width, height: height)).insetBy(dx: -Self.overhang, dy: -Self.overhang))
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
            fragment.draw(at: CGPoint(x: corner.x + frame.minX, y: corner.y + frame.minY), in: context)
        }
        context.restoreGState()
    }

    /// The point of the whole table that shows at `point`: beside the page's
    /// edge, the nearest one on it.
    private func inTable(_ point: CGPoint) -> CGPoint {
        guard let scroll else { return point }
        return CGPoint(x: min(max(0, point.x), scroll.width - 1) + scroll.offset, y: point.y)
    }

    /// The place in the row's paragraph nearest to `point`, from the cells' top-left.
    func offset(at point: CGPoint) -> Int? {
        let point = inTable(point)
        let away = { (cell: Cell) in max(cell.left - point.x, point.x - cell.left - cell.width, 0) }
        guard let cell = cells.min(by: { away($0) < away($1) }) else { return nil }
        // In a column the row has no cell for, the place where a letter opens one.
        if let next, point.x >= (cell.left + cell.width + columns[cells.count].left) / 2, cell.range == cells.last?.range { return next }
        let rows = cell.text.length > 0 ? Self.rows(of: cell) : []
        guard let row = rows.first(where: { point.y < $0.bounds.maxY }) ?? rows.last else { return cell.range.location }
        var nearest = (offset: row.characters.location, distance: CGFloat.infinity)
        // A wrapped row's end is the next one's start.
        let end = row.brokenAt ?? row.characters.upperBound - (row.characters.upperBound < cell.text.length ? 1 : 0)
        for offset in row.characters.location...max(row.characters.location, end) {
            let letter = cell.left + row.x(offset), distance = abs(letter - point.x)
            // Hidden syntax takes no room, so several places share a spot: the
            // one beside the letter under the finger.
            if distance < nearest.distance - 0.5 || distance < nearest.distance + 0.5 && point.x >= letter { nearest = (offset, distance) }
        }
        return cell.range.location + nearest.offset
    }

    /// Where a caret at `offset` of the row's paragraph stands, from the whole
    /// table's top-left: as tall as the letters beside it, and with no width.
    /// Between two cells it stands at the end of the first one's words, and
    /// past the row's last pipe in the column a letter typed there would open.
    func caret(at offset: Int) -> CGRect {
        guard let cell = cells.last(where: { $0.range.location <= offset }) ?? cells.first, offset <= end || cells.count == columns.count else {
            return blank(in: cells.count)
        }
        let rows = cell.text.length > 0 ? Self.rows(of: cell) : []
        let place = min(max(0, offset - cell.range.location), cell.text.length)
        guard let row = rows.last(where: { $0.characters.location <= place }) ?? rows.first else {
            return blank(in: cells.firstIndex { $0.range == cell.range } ?? 0)
        }
        let (top, height) = row.letters
        return CGRect(x: cell.left + min(max(0, row.x(place)), cell.width), y: top, width: 0, height: height)
    }

    /// Where a caret stands in a column with no words.
    private func blank(in column: Int) -> CGRect {
        guard columns.indices.contains(column) else { return CGRect(x: 0, y: 0, width: 0, height: height) }
        let column = columns[column], row = Self.rows(of: Cell(text: line, range: NSRange(), left: 0, width: column.width)).first
        let (top, height) = row?.letters ?? (0, least)
        let left = switch column.side {
        case .leading: column.left
        case .center: column.left + column.width / 2
        case .trailing: column.left + column.width
        }
        return CGRect(x: left, y: top, width: 0, height: height)
    }

    /// The place for a caret a line over or under the one at `offset`, in its
    /// own cell and nearest to `x` of the page; nil past the cell's lines.
    func place(from offset: Int, isDown: Bool, at x: CGFloat) -> Int? {
        guard let cell = cells.last(where: { $0.range.location <= offset }) ?? cells.first, cell.text.length > 0 else { return nil }
        let rows = Self.rows(of: cell), caret = caret(at: offset)
        guard let row = rows.lastIndex(where: { $0.bounds.minY <= caret.midY }), rows.indices.contains(row + (isDown ? 1 : -1)) else { return nil }
        let inside = min(max(x, cell.left - (scroll?.offset ?? 0)), cell.left + cell.width - (scroll?.offset ?? 0) - 1)
        return self.offset(at: CGPoint(x: inside, y: rows[row + (isDown ? 1 : -1)].bounds.midY))
    }

    /// Where the words in `range` of the row's paragraph show, a frame for
    /// each line of a cell, from the cells' top-left. Words scrolled off the
    /// page have none.
    func rects(of range: NSRange) -> [CGRect] {
        let found = frames(of: range) { ($0.bounds.minY, $0.bounds.height) }
        guard let scroll else { return found }
        return found.compactMap { scroll.onPage($0.offsetBy(dx: -scroll.offset, dy: 0)) }
    }

    /// The same, each frame as tall as the letters, without the line's
    /// leading, and one for each line that has words: those off the page are
    /// at its edge, for an agent's mark to keep its height.
    /// Kept: the marks ask for the same words at every frame of a scroll.
    func letterRects(of range: NSRange) -> [CGRect] {
        if letterFrames?.range != range { letterFrames = (range, frames(of: range, \.letters)) }
        let found = letterFrames?.frames ?? []
        guard let scroll else { return found }
        return found.map { frame in
            let left = min(max(0, frame.minX - scroll.offset), scroll.width), right = min(max(0, frame.maxX - scroll.offset), scroll.width)
            return CGRect(x: left, y: frame.minY, width: right - left, height: frame.height)
        }
    }

    private var letterFrames: (range: NSRange, frames: [CGRect])?

    /// The height of the first line of words, on the page or not.
    var firstLineHeight: CGFloat? {
        cells.lazy.compactMap { self.frames(of: $0.range) { ($0.bounds.minY, $0.bounds.height) }.first?.height }.first
    }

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
        if let scroll, point.x < 0 || point.x >= scroll.width { return nil }
        let point = inTable(point)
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

        /// Where the `<br>` that ends it starts: no place is inside one.
        var brokenAt: Int? {
            let letters = line.attributedString.string as NSString
            var start = characters.upperBound - 1
            guard start >= characters.location, letters.character(at: start) == 0x2028 else { return nil }
            while start > characters.location, letters.character(at: start - 1) == 0x200B { start -= 1 }
            return start
        }

        /// TextKit puts the letters of a `<br>` at the line's start: they are
        /// where its words end.
        func x(_ offset: Int) -> CGFloat {
            if let brokenAt, offset >= brokenAt { return bounds.maxX }
            return bounds.minX + line.locationForCharacter(at: offset).x
        }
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

extension NSAttributedString {
    /// How wide the words at `range` read as they are styled, each `<br>` a
    /// new line: their marks, faces and pills need no arithmetic of their own.
    func wordsWidth(_ range: NSRange) -> CGFloat {
        let words = NSMutableAttributedString(attributedString: attributedSubstring(from: range))
        words.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: words.length))
        var start = 0, widest: CGFloat = 0
        for end in EditorSyntax.breaks(in: Array(words.string.utf16)[...]) + [words.length..<words.length] {
            widest = max(widest, words.attributedSubstring(from: NSRange(start..<end.lowerBound)).size().width)
            start = end.upperBound
        }
        return widest
    }
}

extension NSMutableAttributedString {
    /// Lines up the columns of the row `content` of `table`, whose cells fit on
    /// their line `widths` wide: the padding rides on the hidden pipe that
    /// closes each cell.
    func padCells(_ content: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], _ pipes: [Int], _ widths: [CGFloat]) {
        let hasSpace = { (place: Int) in self.mutableString.character(at: content.location + place) == 32 }
        let isHidden = { (place: Int) in (self.attribute(.font, at: content.location + place, effectiveRange: nil) as? HostFont)?.pointSize ?? 99 <= 1 }
        for (cell, room) in zip(cells, table.rooms(after: widths)) {
            guard var closer = pipes.first(where: { $0 >= NSMaxRange(cell) }) else { continue }
            // TextKit places what is right after a kern halfway through it, the
            // caret past the row's last pipe too: the space before has it then.
            if cell.length > 1, hasSpace(closer - 1), isHidden(closer - 1), closer + 1 >= content.length || !hasSpace(closer + 1) { closer -= 1 }
            addAttribute(.kern, value: room, range: NSRange(location: content.location + closer, length: 1))
        }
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
