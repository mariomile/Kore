import AppKit

/// Left and right among a table's cells. The spaces and the pipe between two
/// cells are out of sight, and AppKit, which steps by what is drawn, can go to
/// and fro among them: the step follows the cells instead, from the end of
/// one's words to the start of the next one's, and back the same way.
extension MacNoteTextView {
    /// Where a letter's step from `offset` goes; nil in a row whose Markdown is
    /// always in sight and outside a table. With no line under the last cell,
    /// or above the first, the caret stays.
    func placeInCells(forward: Bool, from offset: Int) -> Int? {
        let line = BlockModel.line(at: offset, in: string as NSString)
        guard let cells = cellWords(in: line, caret: offset), let cell = cells.lastIndex(where: { $0.cell.location <= offset }) ?? cells.indices.first else { return nil }
        // A caret between a cell's words and its pipe is drawn at the words.
        let words = cells[cell].words, caret = min(max(offset, words.location), NSMaxRange(words))
        if forward, afterMarks(caret) >= NSMaxRange(words) {
            return cells.indices.contains(cell + 1) ? cells[cell + 1].words.location : placeUnder(line) ?? caret
        }
        if !forward, beforeMarks(caret) <= words.location {
            return cell > 0 ? NSMaxRange(cells[cell - 1].words) : placeAbove(line) ?? caret
        }
        return place(forward: forward, from: caret, by: .letter)
    }

    /// The first words under a row, past a line out of sight.
    private func placeUnder(_ row: NSRange) -> Int? {
        let text = string as NSString, last = styler?.zoom.map(NSMaxRange) ?? text.length
        var line = row
        repeat {
            let next = NSMaxRange(line)
            guard next < last || next == text.length && next > line.location && text.character(at: next - 1) == 10 else { return nil }
            line = BlockModel.line(at: next, in: text)
        } while isUnseen(line)
        return cellWords(in: line)?.first?.words.location ?? firstWord(after: line.location) ?? line.location
    }

    /// The end of the words above a row, past a line out of sight.
    private func placeAbove(_ row: NSRange) -> Int? {
        let text = string as NSString, first = styler?.zoom?.location ?? styler?.frontmatter.map(NSMaxRange) ?? 0
        var line = row
        repeat {
            guard line.location > first else { return nil }
            line = BlockModel.line(at: line.location - 1, in: text)
        } while isUnseen(line)
        return cellWords(in: line).flatMap(\.last).map { NSMaxRange($0.words) } ?? NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text))
    }

    /// The dashes under a header, or the blank line between two blocks: a
    /// block whose own lines are out of sight, as a drawing, is not passed over.
    private func isUnseen(_ line: NSRange) -> Bool {
        guard let textStorage, line.location < textStorage.length,
              textStorage.attribute(.macUnseen, at: line.location, effectiveRange: nil) != nil else { return false }
        return textStorage.attribute(.macTable, at: line.location, effectiveRange: nil) != nil
            || (string as NSString).substring(with: line).allSatisfy(\.isWhitespace)
    }

    /// `offset`, off the pipes and the spaces around a row's words when it is
    /// among them: at the edge of the nearest words that way.
    func placeInWords(_ offset: Int, forward: Bool) -> Int {
        guard let words = cellWords(in: BlockModel.line(at: offset, in: string as NSString))?.map(\.words),
              !words.isEmpty else { return offset }
        return EditorSyntax.place(offset, among: words, forward: forward)
    }

    /// Where a press at `offset` writes: among the words of its cell, off the
    /// spaces beside a pipe, which show only while they are typed. Past the
    /// row's last pipe it opens a cell.
    func placePressed(_ offset: Int) -> Int {
        guard let cells = cellWords(in: BlockModel.line(at: offset, in: string as NSString)),
              let cell = cells.last(where: { $0.cell.location <= offset }) ?? cells.first, offset <= NSMaxRange(cell.cell) else { return offset }
        return min(max(offset, cell.words.location), NSMaxRange(cell.words))
    }

    /// The `<br>` around, right after or right before `offset` in a row's cell:
    /// it is drawn as the new line it asks for, one step and one delete.
    func lineBreakInCell(beside offset: Int, forward: Bool) -> NSRange? {
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        guard let cell = cellWords(in: line)?.last(where: { $0.cell.location <= offset })?.cell else { return nil }
        return EditorSyntax.breaks(in: Array(text.substring(with: cell).utf16)[...]).lazy
            .map { NSRange(location: cell.location + $0.lowerBound, length: $0.count) }
            .first { forward ? offset >= $0.location && offset < NSMaxRange($0) : offset > $0.location && offset <= NSMaxRange($0) }
    }

    /// The cells of the row at `line`, each with its words, marks included, and
    /// the spaces typed up to `caret`; an empty cell has its caret after its
    /// first space. Nil when the pipes are in sight.
    private func cellWords(in line: NSRange, caret: Int? = nil) -> [(cell: NSRange, words: NSRange)]? {
        guard let textStorage, line.location < textStorage.length,
              let row = textStorage.attribute(.macTable, at: line.location, effectiveRange: nil) as? MacTableRow else { return nil }
        let text = string as NSString, (cells, pipes) = EditorSyntax.tableCells(text.substring(with: MacMarkdownStyler.trimmingNewline(line, text)))
        let isHidden = { (place: Int) in (textStorage.attribute(.font, at: line.location + place, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 <= 1 }
        guard row.cells != nil || (cells.count > 1 || pipes.count > 1) && pipes.last.map(isHidden) == true, !cells.isEmpty,
              // A link's own pipe is a mark, and no cell ends there.
              !pipes.contains(where: { textStorage.attribute(.macHiddenMark, at: line.location + $0, effectiveRange: nil) != nil }) else { return nil }
        let id = styler?.hiddenIdTail(at: line.location, in: text)?.location ?? NSMaxRange(line)
        return EditorSyntax.cellWords(in: MacMarkdownStyler.trimmingNewline(line, text), of: text, caret: caret).filter { $0.cell.location < id }
    }
}
