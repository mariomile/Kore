import UIKit

/// A GFM table, row by row.
extension MarkdownStyler {
    /// A row of a GFM table: the table one soft card, its columns lined up
    /// (pipes hidden, each cell padded to its column's width), the header
    /// row semibold, the `|---|` row folded away but while it is written. The
    /// caret's row is drawn as the others are: its Markdown never shows. In a
    /// table wider than the page the words wrap inside their columns; one with
    /// too many columns for that scrolls sideways.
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
        styleInline(s, lineText, content, active: false)
        let caret = active ? caret : nil
        if table.wraps { wrapCells(s, text, content, line, table, cells, caret: caret); return }
        s.addAttribute(.koreCard, value: part(table.edges), range: line)
        if let lead = lineText.range(of: #"^[ \t]*"#, options: .regularExpression), !lead.isEmpty {
            s.addAttributes(hidden, range: at(NSRange(lead, in: lineText)))
        }
        for pipe in pipes { s.addAttributes(hidden, range: at(NSRange(location: pipe, length: 1))) }
        let widths = cells.map { cell in
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text, caret: caret)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(words)
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
        // With no words in any cell nothing else keeps the row's height.
        if !widths.contains(where: { $0 > 0 }) { p.minimumLineHeight = body.lineHeight * p.lineHeightMultiple }
        // The columns take the whole line, to the point.
        p.tailIndent = 0
        s.addAttribute(.paragraphStyle, value: p, range: line)
        padCells(s, content, table, cells, pipes, widths)
    }

    /// Lines up the columns of a row whose cells fit on their line: the
    /// padding rides on the hidden pipe that closes each cell.
    private func padCells(_ s: NSTextStorage, _ content: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], _ pipes: [Int], _ widths: [CGFloat]) {
        let hasSpace = { (place: Int) in s.mutableString.character(at: content.location + place) == 32 }
        let isHidden = { (place: Int) in (s.attribute(.font, at: content.location + place, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 <= 1 }
        for (cell, room) in zip(cells, table.rooms(after: widths)) {
            guard var closer = pipes.first(where: { $0 >= NSMaxRange(cell) }) else { continue }
            // TextKit places what is right after a kern halfway through it, the
            // caret past the row's last pipe too: the space before has it then.
            if cell.length > 1, hasSpace(closer - 1), isHidden(closer - 1), closer + 1 >= content.length || !hasSpace(closer + 1) { closer -= 1 }
            s.addAttribute(.kern, value: room, range: NSRange(location: content.location + closer, length: 1))
        }
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need (`TableCells`).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], caret: Int?) {
        wash(s, text, content)
        let images = s.attribute(.koreImages, at: line.location, effectiveRange: nil) as? EmbedImages
        let row = TableCells(cells, of: content, in: s, text, table: table, caret: caret, least: (body.lineHeight * 1.15).rounded(.up), prepare: cellParagraph(in: s, at: line.location))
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
        s.addAttribute(.koreCard, value: CardPart(first: table.row == 0, last: table.last, grid: true, columns: table.edges, cells: row, scroll: table.scroll), range: line)
    }

    /// Makes the words of a cell a paragraph of their own, with the chips and
    /// the pictures that the row at `start` of `s` draws among them.
    private func cellParagraph(in s: NSTextStorage, at start: Int) -> (NSMutableAttributedString, NSRange) -> Void {
        let images = s.attribute(.koreImages, at: start, effectiveRange: nil) as? EmbedImages
        let chips = (s.attribute(.koreChips, at: start, effectiveRange: nil) as? DateChips)?.chips ?? []
        let body = body
        return { shown, range in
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
    }

    /// Words being composed in a table: the text keeps its look until they are
    /// committed. The cells drawn are set again from a copy, and in a row that
    /// fits on its line the next columns stay in their place.
    func composeCells(_ storage: NSTextStorage, _ text: NSString, _ edited: NSRange) {
        let line = text.lineRange(for: NSRange(location: edited.location, length: 0)), content = Self.trimmedLine(text, line)
        guard content.length > 0, let row = Self.tableRow(at: line.location, in: storage) else { return }
        guard let cells = row.cells else {
            guard !row.columns.isEmpty, let table = composedTable, table.rows.contains(where: { $0.location == line.location }) else { return }
            let widths = EditorSyntax.cellWords(in: content, of: text, caret: NSMaxRange(edited)).map { storage.wordsWidth($0.words) }
            let (cells, pipes) = EditorSyntax.tableCells(text.substring(with: content))
            return padCells(storage, content, table, cells, pipes, widths)
        }
        var face = baseAttributes
        if row.first { face[.font] = Tokens.prose(Tokens.bodySize, .semibold) }
        let words = text.substring(with: content), whole = NSRange(location: 0, length: content.length)
        let copy = NSTextStorage(string: words, attributes: face)
        styleInline(copy, words, whole, active: false)
        // What the keyboard marks the words with.
        storage.enumerateAttributes(in: NSIntersectionRange(edited, content)) { attributes, run, _ in
            let marks = attributes.filter { [.underlineStyle, .underlineColor, .backgroundColor].contains($0.key) }
            copy.addAttributes(marks, range: NSRange(location: run.location - content.location, length: run.length))
        }
        row.cells = cells.with(EditorSyntax.tableCells(words).cells, of: whole, in: copy, words as NSString, caret: NSMaxRange(edited) - content.location,
                               prepare: cellParagraph(in: copy, at: 0))
        // A line more in a cell takes its room from the page at once.
        guard let grown = row.cells?.height, grown != cells.height,
              let p = (storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        p.paragraphSpacingBefore += grown - cells.height
        storage.addAttribute(.paragraphStyle, value: p, range: line)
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
