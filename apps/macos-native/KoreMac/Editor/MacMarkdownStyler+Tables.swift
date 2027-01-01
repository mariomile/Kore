import AppKit

/// A GFM table, row by row.
extension MacMarkdownStyler {
    /// With the Markdown of every row shown there is nothing to scroll.
    private func scroll(of table: EditorSyntax.TableLayout) -> TableScroll? { marks == .show ? nil : table.scroll }

    /// A row of a GFM table (Tauri's table, the iPhone's styleTableLine):
    /// the columns lined up, each cell padded, the header on a surface tone
    /// and the rows apart by space alone (no grid lines, the Craft rule),
    /// the separator row out of sight until the caret is on it, as a block
    /// break. The caret's row shows its Markdown;
    /// in a table wider than the page the words wrap inside their columns,
    /// and one with too many columns for that scrolls sideways.
    func styleTableLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                                _ table: EditorSyntax.TableLayout, active: Bool) {
        let pad = MacTokens.space3
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = pad
        p.headIndent = pad
        p.tailIndent = -pad
        p.lineHeightMultiple = 1.15
        p.paragraphSpacingBefore = table.above
        p.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, scroll: scroll(of: table)), range: line)
        let lineText = text.substring(with: content)
        let at = { (r: NSRange) in NSRange(location: content.location + r.location, length: r.length) }
        let (cells, pipes) = EditorSyntax.tableCells(lineText)
        if table.row == 1 {
            if active || editingLine {
                s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: content)
            } else {
                hideLine(s, line)
            }
            return
        }
        let face = table.row == 0 ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        s.addAttribute(.font, value: face, range: content)
        styleInline(s, text, content, active: active, base: face)
        let muted = { pipes.forEach { s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: at(NSRange(location: $0, length: 1))) } }
        // Wrapped cells are drawn over a folded line, where the caret would have
        // no height: its row lies as text, whatever the syntax setting.
        if active || editingLine && (table.wraps || table.edges.isEmpty) { muted(); keepRoom(s, content, line, table, style: p); return }
        guard !table.edges.isEmpty else { muted(); return }
        if table.wraps { wrapCells(s, text, content, line, table, cells); return }
        // The columns fit the line to the point, and hidden marks still take a
        // hair each: after an empty last column they would wrap to a row of
        // their own, too low to see, and the caret at the row's end with them.
        p.tailIndent = 0
        if let lead = lineText.range(of: #"^[ \t]*"#, options: .regularExpression), !lead.isEmpty {
            s.addAttributes(Self.hidden, range: at(NSRange(lead, in: lineText)))
        }
        // The pipe that opens the row keeps its height: with no words in any
        // cell the rest is hidden marks, and the caret would have none.
        for pipe in pipes {
            let mark = at(NSRange(location: pipe, length: 1))
            if pipe == pipes.first, pipe < cells.first?.location ?? .max { collapse(s, mark, in: face) } else { s.addAttributes(Self.hidden, range: mark) }
        }
        // As the row reads now, its own comments with the caret in it.
        let widths = cells.map { cell in
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(Self.hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(Self.hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(Self.openMention(s, at: words))
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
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
    /// the rows under it stay where they are.
    private func keepRoom(_ s: NSTextStorage, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, style p: NSMutableParagraphStyle) {
        guard let room = drawnRows.rooms[line.location], table.wraps || table.edges.isEmpty else { return }
        let markdown = NSMutableAttributedString(attributedString: s.attributedSubstring(from: content))
        markdown.removeAttribute(.macTable, range: NSRange(location: 0, length: markdown.length))
        p.paragraphSpacing = table.below + TableCells.spare(in: room, under: markdown, style: p)
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, room: room, scroll: scroll(of: table)), range: line)
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need
    /// (`TableCells`, the iPhone's too).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                           _ table: EditorSyntax.TableLayout, _ cells: [NSRange]) {
        for overlay in overlays {
            let hit = NSIntersectionRange(overlay.range, content)
            if hit.length > 0 { s.addAttributes(overlay.attributes, range: hit) }
        }
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.15
        let row = TableCells(cells, of: content, in: s, text, table: table, least: ((body.ascender - body.descender + body.leading) * 1.15).rounded(.up)) { shown, _ in
            let whole = NSRange(location: 0, length: shown.length)
            shown.removeAttribute(.macTable, range: whole)
            shown.addAttribute(.paragraphStyle, value: p, range: whole)
            Self.openMention(shown, at: whole)
        }
        for key in [NSAttributedString.Key.macChip, .backgroundColor, .strikethroughStyle, .underlineStyle] { s.removeAttribute(key, range: line) }
        s.addAttributes(Self.hidden, range: line)
        let folded = NSMutableParagraphStyle()
        folded.minimumLineHeight = 0.01; folded.maximumLineHeight = 0.01
        folded.paragraphSpacingBefore = table.above + row.height
        folded.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: folded, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, cells: row,
                                                     room: TableRowRoom(height: row.height, column: columnWidth, textSize: Self.bodySize), scroll: table.scroll), range: line)
    }

    /// Gives the icon of a web link that opens a cell its room, and answers
    /// with the cell's words and that room. The room goes on the space before
    /// the link: TextKit places the character right after a kern halfway
    /// through it, and that has to be the hidden `[`, not the first letter,
    /// which the pill is drawn from. A cell with no space there has it on the
    /// `[`; so has a wrapped one, whose pill starts where its line does.
    @discardableResult
    static func openMention(_ s: NSMutableAttributedString, at words: NSRange) -> NSRange {
        guard words.length > 1, s.attribute(.macMention, at: words.location + 1, effectiveRange: nil) != nil,
              s.attribute(.macMention, at: words.location, effectiveRange: nil) == nil else { return words }
        let hasSpace = words.location > 0 && s.mutableString.character(at: words.location - 1) == 32
        let from = hasSpace ? words.location - 1 : words.location
        s.addAttribute(.kern, value: MacMention.lead, range: NSRange(location: from, length: 1))
        return NSRange(from..<NSMaxRange(words))
    }

    /// A cell's width as it reads, away from the caret: styled in a row of its own.
    func cellWidth(_ raw: String, header: Bool) -> CGFloat {
        let words = raw.trimmingCharacters(in: .whitespaces), row = "| \(words) |" as NSString
        let face = header ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        let s = NSTextStorage(string: row as String, attributes: baseAttributes.merging([.font: face]) { $1 })
        let wasEditing = editingLine
        editingLine = false
        defer { editingLine = wasEditing }
        styleInline(s, row, NSRange(location: 0, length: row.length), active: false, base: face)
        let place = NSRange(location: 2, length: (words as NSString).length)
        // Its spaces take no room, as in the note.
        s.addAttributes(Self.hidden, range: NSRange(location: 1, length: 1))
        return ceil(s.wordsWidth(Self.openMention(s, at: place)))
    }
}
