import Foundation

/// ⇧↑↓ over whole blocks: the selection grows away from its anchor and
/// shrinks back to it. Empty lines between blocks are passed, never a stop.
enum BlockReach {
    /// The end of the selected blocks that stays while the other one moves.
    enum Anchor { case top, bottom }

    /// The selection after one press, and the end it reaches out from; nil
    /// when there is nothing more that way. With no `anchor` it grows.
    static func step(from selection: NSRange, anchor: Anchor?, up: Bool, in text: NSString,
                     block: (_ line: NSRange) -> NSRange?) -> (range: NSRange, anchor: Anchor)? {
        let held = BlockModel.blocks(in: selection, of: text, block: block)
        guard let top = held.first, let bottom = held.last else { return nil }
        let nearEnd: Anchor = up ? .top : .bottom, farEnd: Anchor = up ? .bottom : .top
        // The anchor is at the end the press moves toward: give a block back.
        if held.count > 1, anchor == nearEnd {
            let kept = up ? NSUnionRange(top, held[held.count - 2]) : NSUnionRange(held[1], bottom)
            return (kept, nearEnd)
        }
        guard let beyond = closest(to: up ? top.location : NSMaxRange(bottom), up: up, in: text, block: block) else { return nil }
        return (NSUnionRange(beyond, NSUnionRange(top, bottom)), farEnd)
    }

    /// The line start the blocks of `selection` move to, past the block above
    /// or below them, all that is under it included. Words pass a whole list,
    /// never into it. Nil when there is none: items stay under the one that
    /// holds them.
    static func place(past selection: NSRange, up: Bool, in text: NSString, fences: [NSRange]? = nil, block: (_ line: NSRange) -> NSRange?) -> Int? {
        guard var (beyond, isPassingList) = beside(selection, up: up, in: text, block: block) else { return nil }
        if isPassingList {
            let list = BlockOps.list(around: beyond.location, in: text, fences: fences)
            if let first = list.first, let last = list.last { beyond = NSUnionRange(first, last) }
        }
        return up ? BlockModel.line(at: beyond.location, in: text).location : NSMaxRange(beyond)
    }

    /// The block they pass, and whether its whole list goes with it.
    static func beside(_ selection: NSRange, up: Bool, in text: NSString, block: (_ line: NSRange) -> NSRange?) -> (block: NSRange, isPassingList: Bool)? {
        let line = { (range: NSRange) in text.lineRange(for: NSRange(location: range.location, length: 0)) }
        let width = { (range: NSRange) in BlockModel.width(of: text.substring(with: line(range))) }
        let blocks = BlockModel.blocks(in: selection, of: text, block: block), own = blocks.map(width).min() ?? 0
        guard var beyond = closest(to: up ? selection.location : NSMaxRange(selection), up: up, in: text, block: block) else { return nil }
        while up, width(beyond) > own, let holder = BlockModel.item(over: line(beyond), in: text), let all = block(holder) {
            beyond = all
        }
        guard up ? NSMaxRange(beyond) <= selection.location : width(beyond) >= own else { return nil }
        let isItem = { (range: NSRange) in BlockOps.isItem(line(range), in: text) }
        return (beyond, own == 0 && width(beyond) == 0 && isItem(beyond) && !blocks.contains(where: isItem))
    }

    /// The closest block above or below `edge`, over empty lines only.
    static func closest(to edge: Int, up: Bool, in text: NSString, block: (NSRange) -> NSRange?) -> NSRange? {
        var at = edge
        while up ? (at > 0) : (at < text.length) {
            let line = text.lineRange(for: NSRange(location: up ? at - 1 : at, length: 0))
            if let found = block(line) { return found }
            guard BlockModel.isBlank(text.substring(with: line)) else { return nil }
            at = up ? line.location : NSMaxRange(line)
        }
        return nil
    }
}
