import Foundation

/// Blocks set down somewhere else in their note, the lists they left and joined
/// counted again: one edit, and where the blocks are once it is in. The one way
/// they move, by a key, a menu or a drag, on the iPhone and the Mac.
struct BlockMove {
    let edit: BlockOps.Edit
    /// Where each block starts, in text order, and what they cover together.
    let starts: [Int]
    let landed: NSRange
    private let blocks: [NSRange], relocation: BlockOps.Relocation, numbers: [BlockOps.Edit], before: NSString, after: NSString

    /// `blocks` taken to the line that starts at `target`; nil when they stay:
    /// nothing goes over the note's title, nor does the title go anywhere.
    init?(_ blocks: [NSRange], to target: Int, in text: NSString, piece: (_ block: String, _ next: String?, _ previous: String?) -> String = BlockOps.reindented) {
        let blocks = BlockOps.outermost(blocks), top = BlockModel.firstBlock(in: text)
        guard target >= top, blocks.allSatisfy({ $0.location >= top }),
              let move = BlockOps.relocate(blocks, to: target, in: text, piece: piece) else { return nil }
        self.init(blocks, move, to: target, in: text)
    }

    /// `move` of `blocks` with the lists around counted again.
    private init(_ blocks: [NSRange], _ move: BlockOps.Relocation, to target: Int, in text: NSString) {
        let after = text.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
        // The lists they left count on too, each from the number it had.
        let left = blocks.map { (now: move.place(target > $0.location ? $0.location : NSMaxRange($0)), was: $0.location) }
        let places = move.starts.map { (now: $0, was: target) } + left
        var numbers: [BlockOps.Edit] = [], end = 0
        for place in places.sorted(by: { $0.now < $1.now }) where place.now < after.length {
            guard let last = BlockOps.list(around: place.now, in: after).last, NSMaxRange(last) > end else { continue }
            end = NSMaxRange(last)
            numbers += BlockOps.renumbered(around: place.now, in: after, start: BlockOps.firstNumber(around: place.was, in: text)).map { ($0.range, $0.number) }
        }
        (self.blocks, relocation, before, self.after, self.numbers) = (blocks, move, text, after, numbers)
        starts = BlockOps.moved(move.starts, by: numbers)
        landed = BlockOps.moved(move.landed, by: numbers)
        guard let counted = BlockOps.merged(numbers, in: after) else { edit = move.edit; return }
        let done = after.replacingCharacters(in: counted.range, with: counted.replacement) as NSString
        let low = min(move.edit.range.location, counted.range.location)
        let kept = min(text.length - NSMaxRange(move.edit.range), after.length - NSMaxRange(counted.range))
        edit = (NSRange(location: low, length: text.length - kept - low), done.substring(with: NSRange(location: low, length: done.length - kept - low)))
    }

    /// `blocks`, which follow one another (`runs`), one place up or down (`place`); nil when they stay.
    init?(_ blocks: [NSRange], up: Bool, within shown: NSRange? = nil, in text: NSString, fences: [NSRange], block: (_ line: NSRange) -> NSRange?) {
        guard let place = Self.place(for: blocks, up: up, within: shown, in: text, fences: fences, block: block) else { return nil }
        let blocks = BlockOps.outermost(Self.carried(blocks, in: text, fences: fences))
        guard let move = BlockOps.swapped(blocks, to: place, in: text) else { return nil }
        self.init(blocks, move, to: place, in: text)
    }

    /// `blocks` in text order, those with only empty lines between them together:
    /// what goes one place up or down as one.
    static func runs(of blocks: [NSRange], in text: NSString) -> [[NSRange]] {
        BlockOps.outermost(blocks).reduce(into: []) { runs, block in
            if let last = runs.last?.last, BlockModel.isBlank(text.substring(with: NSRange(location: NSMaxRange(last), length: block.location - NSMaxRange(last)))) {
                runs[runs.count - 1].append(block)
            } else {
                runs.append([block])
            }
        }
    }

    /// The line `blocks` go to for one place up or down, past all of what is
    /// beside them; nil when nothing is, or it is out of what is read alone
    /// (`shown`), whose first line stays on top. A title alone takes its
    /// section along, past the section beside it: it leaves no words of its own
    /// behind and takes in none. `block` reads the block a line starts, nil for
    /// one that is nobody's.
    static func place(for blocks: [NSRange], up: Bool, within shown: NSRange? = nil, in text: NSString, fences: [NSRange], block: (_ line: NSRange) -> NSRange?) -> Int? {
        let moving = carried(blocks, in: text, fences: fences)
        guard let first = moving.first, let last = moving.last else { return nil }
        let title = NoteLine(at: first.location, in: text)
        let isSection = moving.count == 1 && title.isTitle && BlockModel.width(ofLine: title.range, in: text) == 0
        let place = isSection ? self.place(ofSection: first, title, up: up, in: text, fences: fences, block: block)
            : BlockReach.place(past: NSUnionRange(first, last), up: up, in: text, fences: fences, block: block)
        guard let place, shown.map({ place > $0.location && place <= NSMaxRange($0) }) != false else { return nil }
        return place
    }

    /// Whether `place` has an answer, asked on every move of the caret: neither
    /// the list nor the sections beside are read to their ends.
    static func hasPlace(for blocks: [NSRange], up: Bool, within shown: NSRange? = nil, in text: NSString, fences: [NSRange], block: (_ line: NSRange) -> NSRange?) -> Bool {
        guard shown == nil else { return place(for: blocks, up: up, within: shown, in: text, fences: fences, block: block) != nil }
        guard blocks.count == 1, case let title = NoteLine(at: blocks[0].location, in: text), title.isTitle else {
            guard let first = blocks.first, let last = blocks.last else { return false }
            return BlockReach.beside(NSUnionRange(first, last), up: up, in: text, block: block) != nil
        }
        guard up, BlockModel.width(ofLine: title.range, in: text) == 0 else {
            return place(for: blocks, up: up, in: text, fences: fences, block: block) != nil
        }
        return BlockReach.closest(to: title.range.location, up: true, in: text, block: block) != nil
            && titles(from: BlockModel.firstBlock(in: text), in: text, fences: fences).first { _ in true }.map { $0.range.location < title.range.location } == true
    }

    /// Where a caret or a selection is after the move: with the words it was in.
    func place(_ selection: NSRange) -> NSRange {
        guard selection.length > 0 else { return NSRange(location: place(selection.location), length: 0) }
        if let first = blocks.first, let last = blocks.last, NSUnionRange(first, last) == selection { return landed }
        let start = place(selection.location)
        return NSRange(location: start, length: max(0, place(NSMaxRange(selection) - 1) + 1 - start))
    }

    private func place(_ place: Int) -> Int {
        let moved: Int
        if let index = blocks.firstIndex(where: { NSLocationInRange(place, $0) || place == before.length && place == NSMaxRange($0) }) {
            // Set in or out, each line keeps its words: count from its end.
            let line = before.lineRange(for: NSRange(location: place, length: 0))
            let above = before.substring(with: NSRange(location: blocks[index].location, length: line.location - blocks[index].location)).utf16.lazy.filter { $0 == 10 }.count
            var now = after.lineRange(for: NSRange(location: relocation.starts[index], length: 0))
            for _ in 0..<above { now = after.lineRange(for: NSRange(location: NSMaxRange(now), length: 0)) }
            moved = max(now.location, NSMaxRange(ImageAtoms.content(of: now, in: after)) - (NSMaxRange(ImageAtoms.content(of: line, in: before)) - place))
        } else {
            moved = relocation.place(place)
        }
        return BlockOps.moved(moved, by: numbers)
    }

    /// What goes along with `blocks`: a title picked alone has its section.
    static func carried(_ blocks: [NSRange], in text: NSString, fences: [NSRange]) -> [NSRange] {
        guard blocks.count == 1, NoteLine(at: blocks[0].location, in: text).isTitle else { return blocks }
        let line = BlockModel.line(at: blocks[0].location, in: text)
        return [BlockModel.trimmed(BlockModel.branch(at: line, in: text, fences: fences), in: text)]
    }

    /// Where the section of `title` goes: over the one above it or under the
    /// one below, or out of the section it is in and into the next, under the
    /// words that one starts with. Over words with no title of theirs it does
    /// not go: they would be its own from then on.
    private static func place(ofSection section: NSRange, _ title: NoteLine, up: Bool, in text: NSString, fences: [NSRange], block: (NSRange) -> NSRange?) -> Int? {
        guard let beside = BlockReach.closest(to: up ? section.location : NSMaxRange(section), up: up, in: text, block: block) else { return nil }
        let level = title.level ?? 7
        let titles = Self.titles(from: up ? BlockModel.firstBlock(in: text) : beside.location, in: text, fences: fences)
        if up {
            var over: NoteLine?
            for above in Array(titles.prefix(while: { $0.range.location < section.location })).reversed() {
                if above.level ?? 7 < over?.level ?? 7 { over = above }
                if above.level ?? 7 <= level { break }
            }
            return over?.range.location
        }
        guard let next = titles.first(where: { _ in true }) else { return nil }
        if next.level == level { return NSMaxRange(BlockModel.trimmed(BlockModel.branch(at: next.range, in: text, fences: fences), in: text)) }
        let end = titles.dropFirst().first(where: { _ in true })?.range.location ?? text.length
        return NSMaxRange(BlockModel.trimmed(NSRange(location: next.range.location, length: end - next.range.location), in: text))
    }

    /// The titles at the margin from `start` on.
    private static func titles(from start: Int, in text: NSString, fences: [NSRange]) -> some Sequence<NoteLine> {
        NoteHeading.lines(from: start, in: text, fences: fences).lazy.filter { $0.isTitle && BlockModel.width(ofLine: $0.range, in: text) == 0 }
    }
}
