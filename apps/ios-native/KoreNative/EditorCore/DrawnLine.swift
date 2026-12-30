import Foundation

/// A line drawn as one thing, with none of its letters on the page: a divider,
/// a row of pictures, a link's card. No key takes a part of it, and no words
/// join it: Backspace beside it selects it whole, and what is typed at its end
/// goes under it. Pure rules over the text; saved posts and pages have their own.
enum DrawnLine {
    /// The one thing `line` is, or its last picture: what Backspace selects.
    static func thing(on line: NoteLine, in text: NSString) -> NSRange? {
        guard line.end > line.range.location else { return nil }
        let words = NSRange(location: line.range.location, length: line.end - line.range.location), raw = text.substring(with: words)
        let isWhole = EditorSyntax.isRule(raw) || EditorSyntax.cardURL(raw) != nil
        guard let thing = isWhole ? words : ImageAtoms.pictureLine(words, in: text)?.last?.range else { return nil }
        // Asked last: it reads the whole note.
        return line.isLiteral ? nil : thing
    }

    /// Whether `selection` is such a thing, or one of a row of pictures.
    static func holds(_ selection: NSRange, in text: NSString) -> Bool {
        guard selection.length > 0 else { return false }
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        guard NSMaxRange(selection) <= NSMaxRange(line), case .things(let things) = CaretMap.Line.drawn(line, in: text) else { return false }
        return (things.contains(selection) || ImageAtoms.content(of: line, in: text) == selection) && !NoteLine(at: selection.location, in: text).isLiteral
    }

    /// Whether letters typed at `caret` go under its line: at the end of a
    /// divider, a row of pictures or a code block, where they would undo it.
    /// More of the marks a divider or a fence is made of go on with it, and
    /// `***` is as well the start of words in bold italic.
    static func writesUnder(_ caret: Int, typing typed: String, in text: NSString) -> Bool {
        // Asked at every letter: the one before it tells most lines apart.
        guard let first = typed.first, !first.isNewline, caret > 0, "-*_`~])".utf16.contains(text.character(at: caret - 1)) else { return false }
        let line = NoteLine(at: caret, in: text)
        guard caret == line.end else { return false }
        let words = NSRange(location: line.range.location, length: line.end - line.range.location), raw = text.substring(with: words)
        let marks = "-*_`~|: "
        if BlockModel.fenceMark(raw) != nil {
            return !marks.contains(first) && BlockModel.fences(in: text).contains { fence in
                fence.location != line.range.location && NSMaxRange(fence) == NSMaxRange(line.range) && BlockModel.isClosed(fence, in: text)
            }
        }
        let isUnder = EditorSyntax.isRule(raw) ? !marks.contains(first) && raw.contains { "- ".contains($0) } : ImageAtoms.pictureLine(words, in: text) != nil
        return isUnder && !line.isLiteral
    }

    /// What Backspace at `caret` selects: the thing its line is, or the one
    /// over it, past a break, when words start there.
    static func before(_ caret: Int, in text: NSString) -> NSRange? {
        let line = NoteLine(at: caret, in: text)
        if caret > line.range.location {
            guard caret <= line.end, "-*_])".utf16.contains(text.character(at: caret - 1)) else { return nil }
            let words = NSRange(location: line.range.location, length: line.end - line.range.location)
            // A picture among words too. (An address is text like any other under its caret.)
            let thing = caret == line.end && EditorSyntax.isRule(text.substring(with: words)) ? words
                : ImageAtoms.atoms(in: text, range: words).first { NSMaxRange($0.range) == caret }?.range
            return thing == nil || line.isLiteral ? nil : thing
        }
        // An empty line just goes.
        guard line.end > line.range.location, let above = BlockGaps.previousLine(over: line.range, in: text) else { return nil }
        return thing(on: NoteLine(at: above.location, in: text), in: text)
    }

    /// What Delete at `caret`, at the end of a line's words, selects: the thing
    /// the line under it is, past a break, the first of a row of pictures.
    static func after(_ caret: Int, in text: NSString) -> NSRange? {
        let line = NoteLine(at: caret, in: text)
        guard caret == line.end, line.end > line.range.location, let under = BlockGaps.nextLine(under: line.range, in: text) else { return nil }
        let next = NoteLine(at: under.location, in: text)
        return thing(on: next, in: text).map { thing in
            ImageAtoms.pictureLine(NSRange(location: next.range.location, length: next.end - next.range.location), in: text)?.first?.range ?? thing
        }
    }
}
