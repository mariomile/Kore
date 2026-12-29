import Foundation

/// What a block that is no list item does one step in or out: words, a heading,
/// a quote, a table, code. One step in, it goes under the item right above it at
/// its level, whatever stands under that item already; one step out, it leaves
/// with all the item has after it, which would be nobody's there. In the file it
/// is plain Markdown: the item's own indent and two spaces, or a number's width.
///
/// Foundation only, no view or layout calls: text in, edits out.
struct UnderItem {
    typealias Edit = BlockOps.Edit

    let text: NSString
    let fences: [NSRange]
    private let walks: LazyWalks
    /// For the lines of the blocks that step in, by where they start: the item
    /// they go under, nil where there is none. What stands right under them at
    /// their level goes the same way.
    private var homes: [Int: NSRange?] = [:]

    init(_ text: NSString, fences: [NSRange], walks: LazyWalks = LazyWalks()) {
        (self.text, self.fences, self.walks) = (text, fences, walks)
    }

    // MARK: Steps

    /// What one step does to a block.
    enum Step {
        /// A list item moves by the note's indent, with what is under it; one
        /// step in it is under `home`, when there is one.
        case item(NSRange, under: NSRange?)
        case into(NSRange, under: NSRange)
        /// With all that follows it in the item it leaves.
        case out(NSRange, of: NSRange)
    }

    /// Walks the blocks of `ranges` that one step moves, in text order, until
    /// `visit` says false. `lead` is how much of a line's indent is no level.
    func eachStep(of ranges: [NSRange], by step: Int, lead: (_ line: NSRange) -> Int, _ visit: (Step) -> Bool) {
        // In a block that stays (up to `held`) only the items move on their own.
        var under = self, end = 0, held = 0
        for range in ranges {
            var at = max(range.location, end)
            while at < min(NSMaxRange(range), text.length) {
                let line = text.lineRange(for: NSRange(location: at, length: 0))
                at = NSMaxRange(line)
                // Asked before its block, which goes on to the paragraph's end.
                if line.location < held, !BlockOps.isItem(line, in: text) { continue }
                guard let (block, isWhole) = under.block(at: line) else { continue }
                // Any line of a table, a quote or a card is its first one's.
                let head = block.location < line.location ? text.lineRange(for: NSRange(location: block.location, length: 0)) : line
                let isItem = BlockOps.isItem(head, in: text)
                if !isItem, head.location < held { continue }
                guard let (done, moved) = under.step(of: block, from: head, by: step, isItem: isItem, isNested: BlockOps.isSetIn(head, after: lead(head), in: text)) else {
                    if isWhole { at = max(at, NSMaxRange(block)) } else { held = max(held, NSMaxRange(block)) }
                    continue
                }
                at = max(at, NSMaxRange(moved))
                if !visit(done) { return }
            }
            end = max(end, at)
        }
    }

    /// What `block`, that starts with `head`, does, and all that moves with it;
    /// nil when it stays.
    private mutating func step(of block: NSRange, from head: NSRange, by step: Int, isItem: Bool, isNested: Bool) -> (Step, moved: NSRange)? {
        if step > 0 {
            let home = home(of: head)
            if isItem {
                place(head, under: home)
                return (.item(block, under: home), block)
            }
            guard let home else { return nil }
            place(block, under: home)
            return (.into(block, under: home), block)
        }
        guard isNested else { return nil }
        if isItem { return (.item(block, under: nil), block) }
        guard let holder = holder(of: head) else { return nil }
        let rest = rest(from: head, under: holder)
        return (.out(rest, of: holder), rest)
    }

    // MARK: Blocks

    /// All that steps with `line`: a quote or a paragraph has several lines,
    /// each a block of its own for the caret. Nil on a line that is none: blank,
    /// or one of the properties. `isWhole` when no item in it moves on its own.
    private func block(at line: NSRange) -> (range: NSRange, isWhole: Bool)? {
        guard !BlockGaps.isBlank(text, line), BlockModel.frontmatter(text).map({ NSLocationInRange(line.location, $0) }) != true else { return nil }
        if let whole = BlockModel.whole(at: line, in: text, fences: fences, walks: walks) ?? EditorSyntax.quote(text, line) { return (whole, true) }
        var block = BlockModel.withDeeper(line, in: text, fences: fences)
        guard BlockGaps.isWords(line, in: text, fences: fences) else { return (block, false) }
        let width = BlockModel.width(ofLine: line, in: text)
        while NSMaxRange(block) < text.length, case let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0)),
              BlockModel.width(ofLine: next, in: text) == width, BlockGaps.isWords(next, in: text, fences: fences) {
            block = NSUnionRange(block, BlockModel.withDeeper(next, in: text, fences: fences))
        }
        return (block, false)
    }

    /// Whether Markdown reads `line` as more of the paragraph right above it:
    /// words with no blank line between. It has no step of its own.
    private func isRunOn(_ line: NSRange) -> Bool {
        guard line.location > 0, BlockGaps.isWords(line, in: text, fences: fences) else { return false }
        let above = NoteLine(at: line.location - 1, in: text)
        if BlockGaps.isBlank(text, above.range) || above.heading != nil { return false }
        if let item = above.item { return above.end > NSMaxRange(item.marker) }
        return BlockGaps.isWords(above.range, in: text, fences: fences)
    }

    // MARK: In

    /// The item the block that starts with `line` goes under: the first line
    /// above it no deeper, an item level with it. Over blocks that step in too
    /// it is theirs.
    private mutating func home(of line: NSRange) -> NSRange? {
        guard let width = BlockModel.width(ofLine: line, in: text), !isRunOn(line) else { return nil }
        var cursor = line.location
        while cursor > 0 {
            var above = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            if let fence = fences.last(where: { NSLocationInRange(above.location, $0) }) { above = text.lineRange(for: NSRange(location: fence.location, length: 0)) }
            cursor = above.location
            guard let inset = BlockModel.width(ofLine: above, in: text), inset <= width else { continue }
            guard inset == width else { return nil }
            if let known = homes[above.location] { return known }
            // A post is closed: nothing goes under it.
            return NoteLine(above, in: text).listItem == nil || EditorSyntax.xCard(text, above) != nil ? nil : above
        }
        return nil
    }

    /// `block` steps in with its lines, under `home`; an item goes its own way,
    /// and what follows it goes where it does.
    private mutating func place(_ block: NSRange, under home: NSRange?) {
        let width = BlockModel.width(ofLine: text.lineRange(for: NSRange(location: block.location, length: 0)), in: text)
        for line in BlockModel.blocks(in: block, of: text, block: { $0 }) where BlockModel.width(ofLine: line, in: text) == width {
            homes[line.location] = .some(home)
        }
    }

    /// The edits that make `block` stand under `home`.
    func into(_ block: NSRange, under home: NSRange) -> [Edit] {
        guard let marker = NoteLine(home, in: text).item else { return [] }
        return moves(block, to: Self.lead(under: marker, at: lead(of: home)))
    }

    /// What a block under an item starts with. Under a task's box: set in as
    /// far as its words, it would be code.
    static func lead(under item: NoteLine.Item, at indent: String) -> String {
        indent + String(repeating: " ", count: item.kind == .number ? item.own.length : 2)
    }

    // MARK: Out

    /// The item the block that starts with `line` stands under.
    private func holder(of line: NSRange) -> NSRange? {
        NoteLine(line, in: text).listItem == nil ? BlockModel.item(over: line, in: text, walks: walks) : nil
    }

    /// The block that starts with `line` and all that follows it under
    /// `holder`: they come out together.
    func rest(from line: NSRange, under holder: NSRange) -> NSRange {
        NSRange(location: line.location, length: NSMaxRange(BlockModel.block(at: holder, in: text, fences: fences, walks: walks)) - line.location)
    }

    /// The edits that take `rest` out of `holder`, one level. Words right under
    /// other words get a blank line, to stay apart from them.
    func out(_ rest: NSRange, of holder: NSRange) -> [Edit] {
        var edits = moves(rest, to: lead(of: holder))
        if !edits.isEmpty, isRunOn(text.lineRange(for: NSRange(location: rest.location, length: 0))) {
            let newline = text.substring(with: NoteLine(at: rest.location - 1, in: text).newline)
            edits[0].replacement = newline + edits[0].replacement
        }
        return edits
    }

    /// The edits that take an item set in as `into` does back to its own
    /// item's level; nil when it stands another way, or its step out would
    /// leave what an open page hides (`lead`).
    func out(ofItem block: NSRange, lead hidden: (_ line: NSRange) -> Int) -> [Edit]? {
        let line = text.lineRange(for: NSRange(location: block.location, length: 0))
        guard let holder = BlockModel.item(over: line, in: text, walks: walks), let marker = NoteLine(holder, in: text).listItem else { return nil }
        let level = lead(of: holder)
        guard BlockModel.width(ofLine: line, in: text) == BlockModel.width(Self.lead(under: marker, at: level)[...]), level.count >= hidden(line) else { return nil }
        return moves(block, to: level)
    }

    // MARK: Lines

    /// Every line of `range` moved with the first, from the whitespace it has
    /// to `new`; tabs and spaces may mix.
    private func moves(_ range: NSRange, to new: String) -> [Edit] {
        let width = BlockModel.width(lead(of: text.lineRange(for: NSRange(location: range.location, length: 0)))[...])
        return BlockModel.blocks(in: range, of: text) { $0 }.compactMap { line in
            guard !BlockGaps.isBlank(text, line) else { return nil }
            let lead = lead(of: line)
            let gone = (0...lead.count).first { BlockModel.width(lead.prefix($0)) >= width } ?? lead.count
            return (NSRange(location: line.location, length: gone), new)
        }
    }

    private func lead(of line: NSRange) -> String { NoteLine(line, in: text).indent(upTo: NSMaxRange(line)) }
}
