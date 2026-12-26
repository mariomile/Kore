import Foundation

/// A line of an item's own text: words set in under its first line
/// (`- a`, a blank line, `  b`). They are in the item for every key, as any
/// block in a list is in Tauri. Foundation only.
struct ItemText {
    typealias Edit = BlockOps.Edit

    let line: NSRange
    /// The whitespace it starts with, all of an empty line.
    let lead: NSRange
    /// The first line of the item it is in.
    let item: NSRange
    private let text: NSString

    /// Nil when `line` is no item's text, or starts a block of its own there.
    init?(_ line: NoteLine, in text: NSString, fences: [NSRange]? = nil) {
        let lead = NSRange(location: line.range.location, length: Self.lead(of: line.range, in: text).utf16.count)
        guard lead.length > 0, line.marker == nil, let item = BlockModel.item(over: line.range, in: text),
              Self.isWords(line.range, in: text, fences: fences ?? BlockModel.fences(in: text)) else { return nil }
        (self.line, self.lead, self.item, self.text) = (line.range, lead, item, text)
    }

    var isEmpty: Bool { BlockGaps.isBlank(text, line) }

    /// What the line starts with one level out.
    var outer: String { Self.lead(of: item, in: text) }

    /// Whether nothing of the item comes after it but its own nested blocks.
    var isLast: Bool {
        NSMaxRange(BlockModel.block(at: item, in: text)) <= NSMaxRange(BlockModel.block(at: line, in: text))
    }

    /// Out of the item, one level, with what the item has under it: left there,
    /// it would be nobody's. Right under other words a blank line keeps it apart.
    func out() -> [Edit] {
        let rest = NSRange(location: line.location, length: NSMaxRange(BlockModel.block(at: item, in: text)) - line.location)
        let above = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
        var edits = Self.moves(rest, from: text.substring(with: lead), to: outer, in: text)
        if !edits.isEmpty, !BlockGaps.isBlank(text, above) { edits[0].replacement = "\n" + edits[0].replacement }
        return edits
    }

    /// One step in or out for the words on `lines`, as Tab and Shift-Tab do it.
    static func step(_ lines: NSRange, back: Bool, in text: NSString) -> [Edit]? {
        back ? ItemText(NoteLine(at: lines.location, in: text), in: text)?.out() : into(lines, in: text)
    }

    /// Whether `step` moves something. Asked on every move of the caret, so
    /// with `fences` it reads no more than the lines up to the item.
    static func canStep(_ lines: NSRange, back: Bool, in text: NSString, fences: [NSRange]) -> Bool {
        let line = NoteLine(at: lines.location, in: text)
        return back ? ItemText(line, in: text, fences: fences) != nil : home(for: line, in: text, fences: fences) != nil
    }

    /// The item the words on `line` go into one step in: the one above at their
    /// level, a blank line between; right under it they are its text already, as
    /// Markdown reads them.
    private static func home(for line: NoteLine, in text: NSString, fences: [NSRange]) -> NSRange? {
        guard line.marker == nil, line.range.location > 0, !BlockGaps.isBlank(text, line.range),
              BlockGaps.blankLine(at: line.range.location - 1, in: text) != nil, let item = sibling(over: line.range, in: text),
              isWords(line.range, in: text, fences: fences) else { return nil }
        return item
    }

    /// The edits that make the words on `lines`, and those right under them, the
    /// text of their `home`.
    private static func into(_ lines: NSRange, in text: NSString) -> [Edit]? {
        let line = NoteLine(at: lines.location, in: text), fences = BlockModel.fences(in: text)
        guard let item = home(for: line, in: text, fences: fences), let marker = NoteLine(item, in: text).item else { return nil }
        let width = BlockModel.width(ofLine: line.range, in: text)
        var rest = BlockModel.block(at: line.range, in: text, fences: fences)
        while NSMaxRange(rest) < text.length, case let next = NoteLine(at: NSMaxRange(rest), in: text), next.marker == nil {
            if BlockGaps.isBlank(text, next.range), next.range.location < NSMaxRange(lines) {
                rest = NSUnionRange(rest, next.range)
            } else if BlockModel.width(ofLine: next.range, in: text) == width, isWords(next.range, in: text, fences: fences) {
                rest = NSUnionRange(rest, BlockModel.block(at: next.range, in: text, fences: fences))
            } else {
                break
            }
        }
        // Under a task's box: set in as far as its words, they would be code.
        let mark = marker.kind == .number ? marker.own.length : 2
        return moves(rest, from: lead(of: line.range, in: text), to: lead(of: item, in: text) + String(repeating: " ", count: mark), in: text)
    }

    /// Words of the note: no block of its own, no code, none of the properties.
    private static func isWords(_ line: NSRange, in text: NSString, fences: [NSRange]) -> Bool {
        BlockGaps.isWords(line, in: text, fences: fences)
            && BlockModel.frontmatter(text).map { NSLocationInRange(line.location, $0) } != true
    }

    /// The item right above `line` at its level, over the lines set in under it.
    private static func sibling(over line: NSRange, in text: NSString) -> NSRange? {
        let width = BlockModel.width(ofLine: line, in: text) ?? 0
        var cursor = line.location
        while cursor > 0 {
            let above = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            cursor = above.location
            guard let inset = BlockModel.width(ofLine: above, in: text), inset <= width else { continue }
            return inset == width && BlockModel.isItem(text.substring(with: above)) ? above : nil
        }
        return nil
    }

    /// Every line of `range` moved with the first, from the whitespace `old` to
    /// `new`; tabs and spaces may mix.
    private static func moves(_ range: NSRange, from old: String, to new: String, in text: NSString) -> [Edit] {
        BlockModel.blocks(in: range, of: text) { $0 }.compactMap { line in
            guard !BlockGaps.isBlank(text, line) else { return nil }
            let lead = lead(of: line, in: text), width = BlockModel.width(old[...])
            let gone = (0...lead.count).first { BlockModel.width(lead.prefix($0)) >= width } ?? lead.count
            return (NSRange(location: line.location, length: gone), new)
        }
    }

    private static func lead(of line: NSRange, in text: NSString) -> String {
        NoteLine(line, in: text).indent(upTo: NSMaxRange(line))
    }
}
