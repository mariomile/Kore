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
    /// or below them, all that is under it included. Nil when there is none:
    /// items stay under the one that holds them.
    static func place(past selection: NSRange, up: Bool, in text: NSString, block: (_ line: NSRange) -> NSRange?) -> Int? {
        let width = { (range: NSRange) in BlockModel.width(of: text.substring(with: text.lineRange(for: NSRange(location: range.location, length: 0)))) }
        let own = BlockModel.blocks(in: selection, of: text, block: block).map(width).min() ?? 0
        guard var beyond = closest(to: up ? selection.location : NSMaxRange(selection), up: up, in: text, block: block) else { return nil }
        while up, width(beyond) > own, let holder = BlockModel.item(over: text.lineRange(for: NSRange(location: beyond.location, length: 0)), in: text), let all = block(holder) {
            beyond = all
        }
        if up { return NSMaxRange(beyond) > selection.location ? nil : text.lineRange(for: NSRange(location: beyond.location, length: 0)).location }
        return width(beyond) < own ? nil : NSMaxRange(beyond)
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
