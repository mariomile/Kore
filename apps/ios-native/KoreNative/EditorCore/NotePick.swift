import Foundation

/// What a pick of the slash menu writes in a note, the same on the iPhone and
/// the Mac: `NoteKeys` takes the `/query` out and makes this edit in its place.
///
/// A block never splits the one its slash was typed in: it goes under it, or
/// takes the place of a line with no words. Foundation only.
enum NotePick: Equatable {
    typealias Edit = PostBlock.Edit

    /// The caret's line made a heading, an item or a quote.
    case marker(String)
    /// The caret's line made a numbered item, the next one of its list.
    case number
    /// Words in the line, the caret so many characters into them.
    case words(String, caret: Int)
    case block(Block)

    struct Block: Equatable {
        enum Caret: Equatable { case at(Int), selecting(NSRange), under }

        let text: String
        let caret: Caret
        /// Right under words, Markdown would make it more of them, or them a
        /// heading (`---`): a blank line goes between.
        var isApart = true
        /// Shown as a card once the caret leaves it: a note never ends on one,
        /// or there would be no line to go on from.
        var isCard = false
    }

    /// The edit at `caret`, nil when the line cannot take it: a marker would
    /// break a table's row or a callout's title.
    func edit(at caret: Int, in text: NSString) -> Edit? {
        let line = NoteLine(at: caret, in: text)
        switch self {
        case .marker(let marker): return Self.retyping(line, to: marker, caret: caret, in: text)
        case .number: return Self.retyping(line, to: "\(BlockGaps.nextNumber(on: line.range, in: text)). ", caret: caret, in: text)
        case .words(let words, let offset):
            return Edit(range: NSRange(location: caret, length: 0), text: words, caret: caret + offset)
        case .block(let block): return Self.placing(block, on: line, in: text)
        }
    }

    private static func retyping(_ line: NoteLine, to marker: String, caret: Int, in text: NSString) -> Edit? {
        let whole = BlockModel.whole(at: line.range, in: text)
        if let whole, whole.location == line.range.location || BlockModel.atom(at: line.range, in: text) != nil { return nil }
        // A page keeps its kind, as under the format bar's keys: Turn into changes it.
        let own = BlockModel.line(at: line.range.location, in: text)
        if PageBlocks.isTitle(own, in: text) { return nil }
        if let edit = PageBlocks.unpaged(own, into: marker, in: text) { return Edit(range: edit.range, text: edit.replacement, caret: PageBlocks.caret(after: edit)) }
        // Inside a callout, or on an item in a quote, the `> ` stays.
        var start = line.range.location
        if let item = line.item, whole != nil || item.isQuoted { start = item.isQuoted ? item.indent.location : NSMaxRange(item.marker) }
        let words = NSRange(location: start, length: NSMaxRange(line.range) - start)
        let retyped = BlockOps.retyped(words, prefix: marker, in: text)
        let marked = BlockGaps.marking(retyped.range, with: retyped.replacement, in: text)
        let caret = max(marked.caret, caret + (marked.text as NSString).length - marked.range.length)
        guard whole == nil, isQuote(marker), startsCallout(NSMaxRange(line.range), in: text) else { return Edit(range: marked.range, text: marked.text, caret: caret) }
        // A quote right over a callout would take it in.
        let rest = NSRange(location: NSMaxRange(marked.range), length: line.end - NSMaxRange(marked.range))
        return Edit(range: NSUnionRange(marked.range, rest), text: marked.text + text.substring(with: rest) + "\n", caret: caret)
    }

    private static func startsCallout(_ at: Int, in text: NSString) -> Bool {
        at < text.length && EditorSyntax.callout(text, BlockModel.line(at: at, in: text))?.block.location == at
    }

    private static func placing(_ block: Block, on line: NoteLine, in text: NSString) -> Edit {
        var range = NSRange(location: line.range.location, length: line.end - line.range.location)
        var over = range.location > 0 ? BlockModel.line(at: range.location - 1, in: text) : nil
        var lead = ""
        if !isFree(line, in: text) {
            let host = BlockModel.trimmed(BlockModel.block(at: line.range, in: text), in: text)
            let last = NoteLine(at: max(host.location, NSMaxRange(host) - 1), in: text)
            range = NSRange(location: last.end, length: 0)
            over = last.range
            lead = "\n"
        }
        if let over, !BlockGaps.isBlank(text, over), block.isApart || isQuote(block.text) && isQuote(text.substring(with: over)) { lead += "\n" }
        let next = NSMaxRange(BlockModel.line(at: NSMaxRange(range), in: text))
        let isLast = next == text.length && NSMaxRange(range) == next
        let isTight = !isLast && next < text.length && !BlockGaps.isBlank(text, BlockModel.line(at: next, in: text))
        let start = range.location + (lead as NSString).length
        let place = switch block.caret {
        case .at(let offset): offset
        case .selecting(let words): words.location
        case .under: (block.text as NSString).length
        }
        let tail = block.caret != .under && isTight || block.isCard && isLast ? "\n" : ""
        return Edit(range: range, text: lead + block.text + tail, caret: start + place)
    }

    /// Whether a block may take the line's place: it has no words, nothing is
    /// nested under it, and it is not in the middle of a callout.
    private static func isFree(_ line: NoteLine, in text: NSString) -> Bool {
        let start = line.marker.map(NSMaxRange) ?? line.range.location
        guard BlockGaps.isBlank(text, NSRange(location: start, length: line.end - start)) else { return false }
        guard let callout = BlockModel.whole(at: line.range, in: text) else {
            return line.marker == nil || BlockModel.block(at: line.range, in: text) == line.range
        }
        return callout.location < line.range.location && NSMaxRange(callout) == NSMaxRange(line.range)
    }

    private static func isQuote(_ line: String) -> Bool { line.drop { $0 == " " || $0 == "\t" }.hasPrefix(">") }
}
