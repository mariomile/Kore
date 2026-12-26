import AppKit

/// Left and right among a table's cells. The spaces and the pipe between two
/// cells are out of sight, and AppKit, which steps by what is drawn, can go to
/// and fro among them: the step follows the cells instead, from the end of
/// one's words to the start of the next one's, and back the same way.
extension MacNoteTextView {
    /// Where a letter's step from `offset` goes; nil in a row whose Markdown is
    /// in sight and outside a table. With no line under the last cell, or above
    /// the first, the caret stays.
    func placeInCells(forward: Bool, from offset: Int) -> Int? {
        let line = BlockModel.line(at: offset, in: string as NSString)
        guard let cells = cellWords(in: line), let cell = cells.lastIndex(where: { $0.cell.location <= offset }) ?? cells.indices.first else { return nil }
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

    /// The cells of the row at `line`, each with its words, marks included; an
    /// empty cell has its caret after its first space. Nil when the pipes are
    /// in sight, or the words are drawn away from the text (`TableCells`).
    private func cellWords(in line: NSRange) -> [(cell: NSRange, words: NSRange)]? {
        guard let textStorage, line.location < textStorage.length,
              let row = textStorage.attribute(.macTable, at: line.location, effectiveRange: nil) as? MacTableRow, row.cells == nil else { return nil }
        let text = string as NSString, (cells, pipes) = EditorSyntax.tableCells(text.substring(with: MacMarkdownStyler.trimmingNewline(line, text)))
        guard pipes.count > 1, let font = textStorage.attribute(.font, at: line.location + pipes[1], effectiveRange: nil) as? NSFont, font.pointSize <= 1,
              // A link's own pipe is a mark, and no cell ends there.
              !pipes.contains(where: { textStorage.attribute(.macHiddenMark, at: line.location + $0, effectiveRange: nil) != nil }) else { return nil }
        let letters = CharacterSet(charactersIn: " \t").inverted, id = styler?.hiddenIdTail(at: line.location, in: text)?.location ?? NSMaxRange(line)
        return cells.filter { line.location + $0.location < id }.map { cell in
            let cell = NSRange(location: line.location + cell.location, length: cell.length), start = text.rangeOfCharacter(from: letters, range: cell).location
            guard start != NSNotFound else { return (cell, NSRange(location: cell.location + min(1, cell.length), length: 0)) }
            return (cell, NSRange(location: start, length: NSMaxRange(text.rangeOfCharacter(from: letters, options: .backwards, range: cell)) - start))
        }
    }
}
