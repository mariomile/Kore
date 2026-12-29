import Foundation

/// A line of an item's own text: words or a title set in under its first line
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
        guard lead.length > 0, line.item == nil, let item = BlockModel.item(over: line.range, in: text),
              line.heading != nil ? !line.isLiteral : Self.isWords(line.range, in: text, fences: fences ?? BlockModel.fences(in: text)) else { return nil }
        (self.line, self.lead, self.item, self.text) = (line.range, lead, item, text)
    }

    var isEmpty: Bool { BlockGaps.isBlank(text, line) }

    /// What the line starts with one level out.
    var outer: String { Self.lead(of: item, in: text) }

    /// Whether nothing of the item comes after it but its own nested blocks.
    var isLast: Bool {
        NSMaxRange(BlockModel.block(at: item, in: text)) <= NSMaxRange(BlockModel.block(at: line, in: text))
    }

    /// Out of the item, one level, with what the item has after it.
    func out() -> [Edit] {
        let under = UnderItem(text, fences: BlockModel.fences(in: text))
        return under.out(under.rest(from: line, under: item), of: item)
    }

    /// Words of the note: no block of its own, no code, none of the properties.
    private static func isWords(_ line: NSRange, in text: NSString, fences: [NSRange]) -> Bool {
        BlockGaps.isWords(line, in: text, fences: fences)
            && BlockModel.frontmatter(text).map { NSLocationInRange(line.location, $0) } != true
    }

    private static func lead(of line: NSRange, in text: NSString) -> String {
        NoteLine(line, in: text).indent(upTo: NSMaxRange(line))
    }
}
