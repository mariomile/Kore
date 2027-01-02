import Foundation

/// Blocks taken out of their note, for good or to go in another one, with no
/// empty line left and the lists they were in counted again. The one way they
/// leave, by a key, a menu or a drag, on the iPhone and the Mac.
struct BlockRemoval {
    /// What goes, in text order, and the numbers that change in the text without it.
    let edits: [BlockOps.Edit], numbers: [BlockOps.Edit]
    /// Where a caret that was in the blocks goes: to what took their place.
    let caret: Int

    /// `blocks` out of `text`; nil when there are none. `keepingWords`: the
    /// person's words under a saved post stay, as Backspace on it leaves them.
    init?(_ blocks: [NSRange], keepingWords: Bool = false, in text: NSString) {
        let edits = keepingWords ? PostBlock.removals(of: blocks, in: text) : BlockOps.removals(of: blocks, in: text).map { ($0, "") }
        guard !edits.isEmpty else { return nil }
        let after = edits.reversed().reduce(text) { $0.replacingCharacters(in: $1.range, with: $1.replacement) as NSString }
        let places = zip(edits, BlockOps.moved(edits.map(\.range.location), by: edits)).map { edit, place in
            edit.replacement.isEmpty ? BlockGaps.caret(afterRemovalAt: place, in: after) : place
        }
        var numbers: [BlockOps.Edit] = [], end = 0
        for place in places where after.length > 0 {
            let place = min(place, after.length - 1), list = BlockOps.list(around: place, in: after)
            guard let first = list.first, let last = list.last, NSMaxRange(last) > end else { continue }
            end = NSMaxRange(last)
            // The list counts from the number it had, also when its first item went.
            let was = edits.reduce(first.location) { at, edit in
                at >= edit.range.location + (edit.replacement as NSString).length ? at - BlockOps.gain(edit) : at
            }
            numbers += BlockOps.renumbered(around: place, in: after, start: BlockOps.firstNumber(around: was, in: text)).map { ($0.range, $0.number) }
        }
        (self.edits, self.numbers) = (edits, numbers)
        caret = BlockOps.moved(places[0], by: numbers)
    }

    /// Where a caret or a selection is once they are out: with the words it was in, or at `caret`.
    func place(_ selection: NSRange) -> NSRange {
        let isIn = edits.contains { edit in
            selection.length > 0 ? NSIntersectionRange(edit.range, selection).length > 0
                : edit.range.location <= selection.location && selection.location <= NSMaxRange(edit.range)
        }
        return isIn ? NSRange(location: caret, length: 0) : BlockOps.moved(BlockOps.moved(selection, by: edits), by: numbers)
    }
}
