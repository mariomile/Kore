import AppKit

/// A GFM table, row by row.
extension MacMarkdownStyler {
    /// With the Markdown of every row shown there is nothing to scroll.
    private func scroll(of table: EditorSyntax.TableLayout) -> TableScroll? { marks == .show ? nil : table.scroll }

    /// A row of a GFM table (Tauri's table, the iPhone's styleTableLine):
    /// the columns lined up, each cell padded, the header on a surface tone,
    /// a line under every row and between the columns (`TableGrid`),
    /// the separator row out of sight but while it is written, as a block
    /// break. The caret's row is drawn as the others are: only a note that
    /// always shows its Markdown (`shown`) has it here too. In a table wider
    /// than the page the words wrap inside their columns, and one with too
    /// many columns for that scrolls sideways.
    func styleTableLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                                _ table: EditorSyntax.TableLayout, shown: Bool) {
        let pad = MacTokens.space3
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = pad
        p.headIndent = pad
        p.tailIndent = -pad
        p.lineHeightMultiple = 1.15
        p.paragraphSpacingBefore = table.above
        p.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, columns: shown || table.row == 1 ? [] : table.edges, scroll: scroll(of: table)), range: line)
        let lineText = text.substring(with: content)
        let at = { (r: NSRange) in NSRange(location: content.location + r.location, length: r.length) }
        let (cells, pipes) = EditorSyntax.tableCells(lineText)
        if table.row == 1 {
            if shown || editingLine {
                s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: content)
            } else {
                hideLine(s, line)
            }
            return
        }
        let face = table.row == 0 ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        s.addAttribute(.font, value: face, range: content)
        styleInline(s, text, content, active: shown, base: face)
        let muted = { pipes.forEach { s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: at(NSRange(location: $0, length: 1))) } }
        guard !shown, !table.edges.isEmpty else { muted(); return }
        let caret = editingLine ? typedTo ?? caret : nil
        if table.wraps { wrapCells(s, text, content, line, table, cells, caret: caret); return }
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
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text, caret: caret)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(Self.hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(Self.hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(Self.openMention(s, at: words))
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
        s.addAttribute(.paragraphStyle, value: p, range: line)
        padCells(s, content, table, cells, pipes, widths)
    }

    /// Lines up the columns of a row whose cells fit on their line: the
    /// padding rides on the hidden pipe that closes each cell.
    private func padCells(_ s: NSTextStorage, _ content: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], _ pipes: [Int], _ widths: [CGFloat]) {
        let hasSpace = { (place: Int) in s.mutableString.character(at: content.location + place) == 32 }
        let isHidden = { (place: Int) in (s.attribute(.font, at: content.location + place, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 <= 1 }
        for (cell, room) in zip(cells, table.rooms(after: widths)) {
            guard var closer = pipes.first(where: { $0 >= NSMaxRange(cell) }) else { continue }
            // TextKit places what is right after a kern halfway through it, the
            // caret past the row's last pipe too: the space before has it then.
            if cell.length > 1, hasSpace(closer - 1), isHidden(closer - 1), closer + 1 >= content.length || !hasSpace(closer + 1) { closer -= 1 }
            s.addAttribute(.kern, value: room, range: NSRange(location: content.location + closer, length: 1))
        }
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need
    /// (`TableCells`, the iPhone's too).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                           _ table: EditorSyntax.TableLayout, _ cells: [NSRange], caret: Int?) {
        for overlay in overlays {
            let hit = NSIntersectionRange(overlay.range, content)
            if hit.length > 0 { s.addAttributes(overlay.attributes, range: hit) }
        }
        let row = TableCells(cells, of: content, in: s, text, table: table, caret: caret, least: ((body.ascender - body.descender + body.leading) * 1.15).rounded(.up), prepare: Self.cellParagraph)
        for key in [NSAttributedString.Key.macChip, .backgroundColor, .strikethroughStyle, .underlineStyle] { s.removeAttribute(key, range: line) }
        s.addAttributes(Self.hidden, range: line)
        let folded = NSMutableParagraphStyle()
        folded.minimumLineHeight = 0.01; folded.maximumLineHeight = 0.01
        folded.paragraphSpacingBefore = table.above + row.height
        folded.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: folded, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, columns: table.edges, cells: row, scroll: table.scroll), range: line)
    }

    /// Makes the words of a cell a paragraph of their own.
    private static func cellParagraph(_ words: NSMutableAttributedString, _ range: NSRange) {
        let whole = NSRange(location: 0, length: words.length), style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.15
        words.removeAttribute(.macTable, range: whole)
        words.addAttribute(.paragraphStyle, value: style, range: whole)
        openMention(words, at: whole)
    }

    /// Words being composed in a table: the text keeps its look until they are
    /// committed. The cells drawn are set again from a copy, and in a row that
    /// fits on its line the next columns stay in their place.
    func composeCells(_ s: NSTextStorage, _ text: NSString, _ edited: NSRange) {
        let line = text.paragraphRange(for: NSRange(location: edited.location, length: 0)), content = Self.trimmingNewline(line, text)
        guard content.length > 0, let row = Self.tableRow(at: line.location, in: s) else { return }
        guard let cells = row.cells else {
            guard marks != .show, let table = composedTable, table.rows.contains(where: { $0.location == line.location }), !table.edges.isEmpty else { return }
            let widths = EditorSyntax.cellWords(in: content, of: text, caret: NSMaxRange(edited)).map { s.wordsWidth(Self.openMention(s, at: $0.words)) }
            let (cells, pipes) = EditorSyntax.tableCells(text.substring(with: content))
            return padCells(s, content, table, cells, pipes, widths)
        }
        let face = row.first ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        let words = text.substring(with: content) as NSString, whole = NSRange(location: 0, length: content.length)
        let copy = NSTextStorage(string: words as String, attributes: baseAttributes.merging([.font: face]) { $1 })
        let wasEditing = editingLine
        editingLine = true
        defer { editingLine = wasEditing }
        styleInline(copy, words, whole, active: false, base: face)
        // What the input method marks the words with.
        s.enumerateAttributes(in: NSIntersectionRange(edited, content)) { attributes, run, _ in
            let marks = attributes.filter { [.underlineStyle, .underlineColor, .backgroundColor].contains($0.key) }
            copy.addAttributes(marks, range: NSRange(location: run.location - content.location, length: run.length))
        }
        row.cells = cells.with(EditorSyntax.tableCells(words as String).cells, of: whole, in: copy, words, caret: NSMaxRange(edited) - content.location, prepare: Self.cellParagraph)
        // A line more in a cell takes its room from the page at once.
        guard let grown = row.cells?.height, grown != cells.height,
              let folded = (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        folded.paragraphSpacingBefore += grown - cells.height
        s.addAttribute(.paragraphStyle, value: folded, range: line)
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
