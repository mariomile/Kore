import UIKit

/// A GFM table, row by row.
extension MarkdownStyler {
    /// A row of a GFM table: the table one soft card, its columns lined up
    /// (pipes hidden, each cell padded to its column's width), the header
    /// row semibold, the `|---|` row folded away. On the caret's line the
    /// row shows its Markdown. In a table wider than the page the words wrap
    /// inside their columns; one with too many columns for that scrolls sideways.
    func styleTableLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, active: Bool) {
        // Tauri's table: full width, a 1pt grid, each cell padded.
        let pad = Tokens.space3
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = pad
        p.headIndent = pad
        p.tailIndent = -pad
        p.lineHeightMultiple = 1.15
        p.paragraphSpacingBefore = table.above
        p.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: p, range: line)
        let part = { (columns: [CGFloat]) in
            CardPart(first: table.row == 0, last: table.last, grid: true, columns: columns, scroll: table.scroll)
        }
        s.addAttribute(.koreCard, value: part([]), range: line)
        let lineText = text.substring(with: content)
        let at = { (r: NSRange) in NSRange(location: content.location + r.location, length: r.length) }
        let (cells, pipes) = EditorSyntax.tableCells(lineText)
        if table.row == 1 {
            if active {
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: content)
            } else {
                s.addAttributes(hidden, range: line)
                s.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
            }
            return
        }
        if table.row == 0 { s.addAttribute(.font, value: Tokens.prose(Tokens.bodySize, .semibold), range: content) }
        styleInline(s, lineText, content, active: active)
        let muted = { pipes.forEach { s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: at(NSRange(location: $0, length: 1))) } }
        guard !active else { muted(); keepRoom(s, content, line, table, style: p); return }

        guard !table.edges.isEmpty else { muted(); return }
        if table.wraps { wrapCells(s, text, content, line, table, cells); return }
        s.addAttribute(.koreCard, value: part(table.edges), range: line)
        if let lead = lineText.range(of: #"^[ \t]*"#, options: .regularExpression), !lead.isEmpty {
            s.addAttributes(hidden, range: at(NSRange(lead, in: lineText)))
        }
        for pipe in pipes { s.addAttributes(hidden, range: at(NSRange(location: pipe, length: 1))) }
        let widths = cells.map { cell in
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(words)
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
        // The columns take the whole line, to the point.
        p.tailIndent = 0
        s.addAttribute(.paragraphStyle, value: p, range: line)
        for (column, cell) in cells.enumerated() {
            // The last cell needs no padding: nothing lines up after it.
            guard column < cells.count - 1, column < table.widths.count else { continue }
            let room = table.widths[column] - widths[column] - table.lead(of: widths[column], in: column)
                + 2 * pad + table.lead(of: widths[column + 1], in: column + 1)
            // The padding rides on the hidden pipe that closes the cell.
            let closer = pipes.first { $0 >= NSMaxRange(cell) } ?? (NSMaxRange(cell) - 1)
            s.addAttribute(.kern, value: max(0, room), range: at(NSRange(location: closer, length: 1)))
        }
    }

    /// The caret's row in a table that wraps is no lower than its cells were:
    /// the rows under it stay where they are. Not with a picture in it, which
    /// has its own room.
    private func keepRoom(_ s: NSTextStorage, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, style p: NSMutableParagraphStyle) {
        guard let room = drawnRows.rooms[line.location], table.wraps || table.edges.isEmpty,
              s.attribute(.koreImages, at: line.location, effectiveRange: nil) == nil else { return }
        let markdown = NSMutableAttributedString(attributedString: s.attributedSubstring(from: content))
        markdown.removeAttribute(.koreCard, range: NSRange(location: 0, length: markdown.length))
        let spare = TableCells.spare(in: room, under: markdown, style: p)
        p.paragraphSpacing = table.below + spare
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreCard, value: CardPart(first: table.row == 0, last: table.last, grid: true, room: room, spare: spare, scroll: table.scroll), range: line)
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need (`TableCells`).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange]) {
        wash(s, text, content)
        let images = s.attribute(.koreImages, at: line.location, effectiveRange: nil) as? EmbedImages
        let chips = (s.attribute(.koreChips, at: line.location, effectiveRange: nil) as? DateChips)?.chips ?? []
        let row = TableCells(cells, of: content, in: s, text, table: table, least: (body.lineHeight * 1.15).rounded(.up)) { shown, range in
            let whole = NSRange(location: 0, length: shown.length)
            let inline = (images?.inline ?? []).filter { NSLocationInRange($0.index, range) }
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = 1.15
            p.minimumLineHeight = inline.map(\.size.height).max() ?? 0
            shown.addAttribute(.paragraphStyle, value: p, range: whole)
            for key in [NSAttributedString.Key.koreCard, .koreChips, .koreImages] { shown.removeAttribute(key, range: whole) }
            // What is drawn at a character counts from the paragraph's start.
            let own = chips.filter { NSLocationInRange($0.index, range) }.map { $0.moved(by: -range.location) }
            if !own.isEmpty { shown.addAttribute(.koreChips, value: DateChips(own), range: whole) }
            // On the page a line's end keeps it as tall as text. A cell has
            // none: a day alone on its line does it with its first character.
            // A blank that takes no room, so no ink laid over the words shows it.
            for chip in own where chip.hidesText {
                let first = NSRange(location: chip.index, length: 1), blank = "\u{A0}"
                shown.replaceCharacters(in: first, with: blank)
                shown.addAttributes([.font: body, .kern: -(blank as NSString).size(withAttributes: [.font: body]).width], range: first)
            }
            if !inline.isEmpty { shown.addAttribute(.koreImages, value: EmbedImages([], inline: inline.map { $0.moved(by: -range.location) }, indent: 0), range: whole) }
        }
        for key in [NSAttributedString.Key.koreChips, .koreImages, .backgroundColor, .strikethroughStyle, .underlineStyle] { s.removeAttribute(key, range: line) }
        s.addAttributes(hidden, range: line)
        let p = collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore = table.above + row.height
        p.paragraphSpacing = table.below
        // Pictures with no size of their own stand above the row, as on any line.
        if let blocks = images?.blocks, !blocks.isEmpty {
            p.paragraphSpacingBefore += blocks.reduce(Tokens.space1) { $0 + $1.size.height + Tokens.space2 }
            s.addAttribute(.koreImages, value: EmbedImages(blocks, inline: [], indent: Tokens.space3), range: line)
        }
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreCard, value: CardPart(first: table.row == 0, last: table.last, grid: true, columns: table.edges, cells: row,
                                                    room: TableRowRoom(height: row.height, column: contentWidth, textSize: Tokens.bodySize), scroll: table.scroll), range: line)
    }

    /// What a mention's pill adds to its words: the site's icon and the ends.
    static let mentionRoom = 2 * DateChip.tagPad + DateChip.faviconSize + DateChip.iconGap + 2

    /// A cell's width as it reads, away from the caret: styled in a row of its own.
    func cellWidth(_ raw: String, header: Bool) -> CGFloat {
        let words = raw.trimmingCharacters(in: .whitespaces), row = "| \(words) |"
        var face = baseAttributes
        if header { face[.font] = Tokens.prose(Tokens.bodySize, .semibold) }
        let s = NSTextStorage(string: row, attributes: face)
        styleInline(s, row, NSRange(location: 0, length: s.length), active: false)
        return ceil(s.wordsWidth(NSRange(location: 2, length: (words as NSString).length)))
    }
}
