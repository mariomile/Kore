import Foundation

/// Whole lines selected, as selected blocks are, and what is written over them:
/// it takes the place of their words, and the last line's break stays, so the
/// line under them never joins it. Words in place of a block that stood by
/// itself (code, a table, a divider) get the breaks they need.
///
/// Foundation only: text in, edits out.
struct WholeLines {
    private let first: NoteLine, last: NoteLine
    private let text: NSString

    /// Nil for any other selection, and where a line is only a line: a part of
    /// a code block, of a table or of the properties.
    init?(_ selection: NSRange, in text: NSString) {
        let end = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: .backwards, range: selection)
        guard end.location != NSNotFound else { return nil }
        first = NoteLine(at: selection.location, in: text)
        last = NoteLine(at: end.location, in: text)
        self.text = text
        guard first.range.location == selection.location, last.end <= NSMaxRange(selection),
              BlockModel.frontmatter(text).map({ NSLocationInRange(selection.location, $0) }) != true else { return nil }
        let fences = BlockModel.fences(in: text)
        for line in [first, last] {
            guard let atom = BlockModel.atom(at: line.range, in: text, fences: fences) else { continue }
            guard atom.location >= selection.location, NoteLine(at: NSMaxRange(atom) - 1, in: text).end <= NSMaxRange(selection) else { return nil }
        }
    }

    /// `string`, typed or pasted. Words go where the first line's were, after
    /// its marker and with its `^id`, more lines of them under it. A block of
    /// its own (an item, a heading, code) takes the marker's place too, as deep;
    /// a single letter is never one, a typed `>` or `-` included.
    func writing(_ string: String) -> PostBlock.Edit {
        let string = Self.outdented(string.trimmingCharacters(in: .newlines)), line = first.range.location
        guard string.count > 1, startsBlock(string) else { return write(hung(string), from: wordsStart, id: id) }
        let start = first.item.map { NSMaxRange($0.indent) } ?? (first.heading?.location ?? wordsStart)
        return write(Self.set(string, under: text.substring(with: NSRange(location: line, length: start - line))), from: start, id: "")
    }

    private func startsBlock(_ string: String) -> Bool {
        let note = string as NSString
        return NoteLine(at: 0, in: note).marker != nil || BlockModel.atom(at: note.lineRange(for: NSRange(location: 0, length: 0)), in: note) != nil
    }

    /// The lines of `string` after its first, under the first line's words.
    private func hung(_ string: String) -> String {
        if let item = first.item, first.listItem == nil { return Self.set(string, under: item.hang) }
        let marker = text.substring(with: NSRange(location: first.range.location, length: wordsStart - first.range.location))
        return TypingRules.pasteInItem(string, line: marker, caret: (marker as NSString).length)?.text ?? string
    }

    private static func set(_ string: String, under lead: String) -> String {
        string.replacingOccurrences(of: #"\n(?=[^\n])"#, with: "\n" + NSRegularExpression.escapedTemplate(for: lead), options: .regularExpression)
    }

    /// `string`, a copy of whole lines, as it goes on the empty line at `place`:
    /// as deep as the item right under it, else at the margin the caret is at.
    /// As it is on any other line.
    static func landing(_ string: String, at place: Int, in text: NSString) -> String {
        let line = BlockModel.line(at: place, in: text)
        guard ImageAtoms.content(of: line, in: text).length == 0 else { return string }
        let under = NSMaxRange(line) < text.length ? BlockModel.line(at: NSMaxRange(line), in: text) : NSRange(location: text.length, length: 0)
        let lead = line.length > 0 && BlockOps.isItem(under, in: text) ? String(text.substring(with: under).prefix { $0 == " " || $0 == "\t" }) : ""
        return lead + set(outdented(string), under: lead)
    }

    /// A nested block brings the depth it had: it takes the one of the place it goes to.
    static func outdented(_ string: String) -> String {
        let indent = string.prefix { $0 == " " || $0 == "\t" }
        guard string.count > 1, !indent.isEmpty else { return string }
        return string.components(separatedBy: "\n").map { line in
            line.hasPrefix(indent) ? String(line.dropFirst(indent.count)) : String(line.drop { $0 == " " || $0 == "\t" })
        }.joined(separator: "\n")
    }

    /// Where the first line's words start: past its marker, or past what sets it in.
    private var wordsStart: Int {
        first.marker == nil ? first.range.location + (first.indent(upTo: first.end) as NSString).length : first.words
    }

    /// A page goes with its lines, so its id does too.
    private var id: String {
        let isPage = EmbedSyntax.pageId(text.substring(with: NSRange(location: first.range.location, length: first.end - first.range.location))) != nil
        return isPage ? "" : first.id.map(text.substring(with:)) ?? ""
    }

    /// `string` from `start` to the last line's end, the caret after its words
    /// and `id` on its first line. An id it brings is hidden: the caret stays before it.
    private func write(_ string: String, from start: Int, id: String) -> PostBlock.Edit {
        let line = first.range.location, lead = text.substring(with: NSRange(location: line, length: start - line))
        let over = first.marker == nil ? BlockGaps.breakOver(string, inPlaceOf: first.range, in: text) : ""
        let from = over.isEmpty ? start : line, above = over.isEmpty ? "" : over + lead
        let written = above + BlockIds.named(string, by: id), under = BlockGaps.breakUnder(lead + string, inPlaceOf: last, in: text)
        let note = string as NSString, hidden = NoteLine(at: note.length, in: note).id?.length ?? 0
        return .init(range: NSRange(location: from, length: max(from, last.end) - from), text: written + under,
                     caret: from + ((string.contains("\n") ? written : above + string) as NSString).length - hidden)
    }
}
