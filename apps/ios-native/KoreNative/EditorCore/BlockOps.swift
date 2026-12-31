import Foundation

/// The edits on blocks, the same on iPhone and Mac: move, drag, indent,
/// duplicate, delete, retype, copy and a table row's move. Each one is a
/// pure function from the note's text (and the block or caret) to the span
/// it replaces, the replacement and where the caret goes; the host applies
/// it as one typed change, so it is one undo step. What a block is lives in
/// `BlockModel`.
enum BlockOps {
    /// A span of the note and what replaces it.
    typealias Edit = (range: NSRange, replacement: String)

    /// `edits` (in text order) as one: a view does all of its work after each.
    static func merged(_ edits: [Edit], in text: NSString) -> Edit? {
        guard let first = edits.first else { return nil }
        var written = "", at = first.range.location
        for edit in edits {
            written += text.substring(with: NSRange(location: at, length: edit.range.location - at)) + edit.replacement
            at = NSMaxRange(edit.range)
        }
        return (NSRange(location: first.range.location, length: at - first.range.location), written)
    }

    /// `place` once `edits` are in: moved by what those above it added or took.
    static func moved(_ place: Int, by edits: [Edit]) -> Int { moved([place], by: edits)[0] }

    /// The same for many places; they and `edits` are in text order.
    static func moved(_ places: [Int], by edits: [Edit]) -> [Int] {
        var gained = 0, next = edits[...]
        return places.map { place in
            while let edit = next.first, edit.range.location < place {
                gained += gain(edit)
                next.removeFirst()
            }
            return place + gained
        }
    }

    /// The same for both ends of a range.
    static func moved(_ range: NSRange, by edits: [Edit]) -> NSRange {
        let ends = moved([range.location, NSMaxRange(range)], by: edits)
        return NSRange(location: ends[0], length: ends[1] - ends[0])
    }

    static func gain(_ edit: Edit) -> Int { (edit.replacement as NSString).length - edit.range.length }

    /// The lines of `range`, and whether the last one ends with a newline.
    static func lines(of range: NSRange, in text: NSString) -> (lines: [String], newline: Bool) {
        // (To a String, `\r\n` holds no `\n`.)
        var lines = text.substring(with: range).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newline = lines.count > 1 && lines.last == ""
        if newline { lines.removeLast() }
        return (lines, newline)
    }

    struct Move: Equatable {
        /// The span the edit replaces, and what replaces it.
        let range: NSRange
        let replacement: String
        /// Where the caret goes: the same spot in the moved block.
        let caret: Int
    }

    /// `blocks` in text order; an item picked with one that holds it goes
    /// along in that one.
    static func outermost(_ blocks: [NSRange]) -> [NSRange] {
        blocks.sorted { ($0.location, -$0.length) < ($1.location, -$1.length) }.reduce(into: []) { blocks, block in
            if let last = blocks.last, block.location < NSMaxRange(last) { return }
            blocks.append(block)
        }
    }

    // MARK: Drag

    /// Blocks set down somewhere else in their note: the edit, and where each
    /// of them starts and what they cover together once it is in.
    struct Relocation {
        let edit: Edit
        let starts: [Int]
        let landed: NSRange
        /// Where a place that did not move with them is now.
        let place: (Int) -> Int
    }

    /// `blocks`, which follow one another, and what is beside them up to
    /// `place`, each where the other was. The empty lines between the two stay
    /// between them, so a loose list stays loose and a tight one tight; one that
    /// stood apart is not set against a new neighbour.
    static func swapped(_ blocks: [NSRange], to place: Int, in text: NSString) -> Relocation? {
        guard let first = blocks.first, let last = blocks.last else { return nil }
        let mine = NSUnionRange(first, last), isUp = place <= mine.location
        guard isUp || place >= NSMaxRange(mine) else { return nil }
        let upper = isUp ? BlockModel.trimmed(NSRange(location: place, length: mine.location - place), in: text) : mine
        var lower = isUp ? mine : NSRange(location: NSMaxRange(mine), length: place - NSMaxRange(mine))
        while lower.length > 0, let blank = BlockGaps.blankLine(at: lower.location, in: text) {
            lower = NSRange(location: NSMaxRange(blank), length: max(0, NSMaxRange(lower) - NSMaxRange(blank)))
        }
        guard upper.length > 0, lower.length > 0 else { return nil }

        let whole = NSUnionRange(upper, lower), between = NSRange(location: NSMaxRange(upper), length: lower.location - NSMaxRange(upper))
        let newline = newline(in: text), over = text.substring(to: whole.location), end = NSMaxRange(whole)
        let above = whole.location <= body(of: text) ? nil : text.substring(with: text.lineRange(for: NSRange(location: whole.location - 1, length: 0)))
        let below = end < text.length ? text.substring(with: text.lineRange(for: NSRange(location: end, length: 0))) : nil
        // The last line of a note may have no newline: the one that takes its place has none.
        let isOpen = text.character(at: end - 1) != 10
        let rising = text.substring(with: lower) + (isOpen ? newline : ""), sinking = text.substring(with: upper)
        let top = needsBreak(above, rising, isApart: standsApart(extent(of: lower, in: text), in: text), over: over) ? newline : ""
        let raised = over + top + rising
        let middle = between.length > 0 ? text.substring(with: between) : BlockGaps.runsOn(sinking, under: raised) ? newline : ""
        let bottom = needsBreak(sinking, below, isApart: standsApart(extent(of: upper, in: text), in: text), over: raised + middle + sinking) ? newline : ""

        let length = { (piece: String) in (piece as NSString).length }
        var written = top + rising + middle + sinking + bottom
        if isOpen { written = (written as NSString).substring(to: length(written) - length(newline)) }
        let risen = whole.location + length(top), gap = risen + length(rising), sunk = gap + length(middle), growth = length(written) - whole.length
        let start = isUp ? risen : sunk, moved = isUp ? length(rising) : upper.length
        return Relocation(edit: (whole, written), starts: blocks.map { start + $0.location - mine.location },
                          landed: NSRange(location: start, length: min(moved, text.length + growth - start))) { place in
            if place < whole.location { return place }
            if place >= end { return place + growth }
            if NSLocationInRange(place, mine) { return isUp ? risen : whole.location }
            if NSLocationInRange(place, between) { return gap + min(place - between.location, length(middle)) }
            return isUp ? sunk + place - upper.location : risen + place - lower.location
        }
    }

    /// `blocks` taken out and set down together, in order, at the line
    /// starting at `target` (a block drag); nil when they stay where they are.
    /// No empty line stays where they were (`removals`), and a block that
    /// stood apart from its neighbours stands apart where it lands, except
    /// right under a heading, and beside an item when it is one. So do words
    /// that what is above would take in (`BlockGaps.runsOn`). `piece` may
    /// rewrite a block's Markdown for its place, between the lines `next` and `previous`.
    static func relocate(_ blocks: [NSRange], to target: Int, in text: NSString,
                         piece: (_ block: String, _ next: String?, _ previous: String?) -> String = { block, _, _ in block }) -> Relocation? {
        // Work with every line ending in a newline; a note without a final
        // one gets it back off at the end.
        let open = text.length > 0 && !text.hasSuffix("\n")
        let whole = open ? text.appending("\n") as NSString : text
        let blocks = outermost(blocks).map { block in
            NSRange(location: block.location, length: block.length + (open && NSMaxRange(block) == text.length ? 1 : 0))
        }
        let target = listEnd(before: open && target == text.length ? whole.length : target, for: blocks, in: whole)
        guard let first = blocks.first, !blocks.contains(where: { target > $0.location && target < NSMaxRange($0) }) else { return nil }

        let gone = removals(of: blocks, in: whole)
        let kept = gone.reversed().reduce(whole) { $0.replacingCharacters(in: $1, with: "") as NSString }
        let at = target - gone.reduce(0) { $0 + max(0, min(target, NSMaxRange($1)) - $1.location) }
        let previous = at > body(of: whole) ? kept.substring(with: kept.lineRange(for: NSRange(location: at - 1, length: 0))) : nil
        let next = at < kept.length ? kept.substring(with: kept.lineRange(for: NSRange(location: at, length: 0))) : nil

        let isApart = blocks.contains { standsApart(extent(of: $0, in: whole), in: whole) }
        // Right over a title only what stood apart itself does, or in a place with room.
        let isApartOverTitle = isApart && (previous.map(BlockModel.isBlank) != false || blocks.contains { standsApart($0, in: whole) })
        // Set down where they are, they stand as they stood.
        let isTogether = zip(blocks, blocks.dropFirst()).allSatisfy { NSMaxRange($0) == $1.location }
        let isMoved = !isTogether || target < first.location || target > NSMaxRange(blocks[blocks.count - 1])
        let over = kept.substring(to: at)
        var landed = "", above = previous
        let newline = newline(in: text)
        // The blank line between two blocks that end up side by side.
        let gap = { (above: String?, below: String?) -> String in
            needsBreak(above, below, isApart: below.map(BlockModel.isHeading) == true ? isApartOverTitle : isApart, over: over + landed, isMoved: isMoved) ? newline : ""
        }
        var starts: [Int] = []
        for block in blocks {
            let moved = piece(whole.substring(with: block), next, previous)
            landed += gap(above, moved)
            starts.append(at + (landed as NSString).length)
            landed += moved
            above = moved
        }
        let end = at + (landed as NSString).length
        landed += gap(above, next)

        var result = kept.replacingCharacters(in: NSRange(location: at, length: 0), with: landed) as NSString
        if open { result = result.substring(to: result.length - 1) as NSString }
        // Nothing changed before the first of the two places, or after the last.
        let low = min(gone.first?.location ?? first.location, target)
        let high = min(max(gone.last.map(NSMaxRange) ?? first.location, target), text.length)
        let range = NSRange(location: low, length: high - low)
        let replacement = result.substring(with: NSRange(location: low, length: result.length - (text.length - high) - low))
        guard replacement != text.substring(with: range) else { return nil }
        let top = starts.first ?? at
        return Relocation(edit: (range, replacement), starts: starts, landed: NSRange(location: top, length: min(end, result.length) - top),
                          place: { [added = (landed as NSString).length] place in
            let left = place - gone.reduce(0) { $0 + max(0, min(place, NSMaxRange($1)) - $1.location) }
            return left < at ? left : left + added
        })
    }

    /// Whether a blank line goes between two blocks that end up side by side:
    /// one of them stood apart, or `below` would be taken in by the text `over` it.
    /// `over` ends with `above`.
    private static func needsBreak(_ above: String?, _ below: String?, isApart: Bool, over: @autoclosure () -> String, isMoved: Bool = true) -> Bool {
        guard let above, let below, !BlockModel.isBlank(above), !BlockModel.isBlank(below) else { return false }
        // Of a section the last line, not the title it starts with.
        guard !BlockModel.isHeading(above.split(whereSeparator: \.isNewline).last.map(String.init) ?? above) else { return false }
        if isApart, !(BlockModel.isItem(below) && (BlockModel.isItem(above) || endsInItem(over()))) { return true }
        return isMoved && BlockGaps.runsOn(below, under: over())
    }

    /// Whether `text` ends with words set in under a list item, which are of its list.
    private static func endsInItem(_ text: String) -> Bool {
        let text = text as NSString, last = text.lineRange(for: NSRange(location: max(0, text.length - 1), length: 0))
        guard isSetIn(last, in: text) else { return false }
        let list = list(around: last.location, in: text)
        return list.last.map { NSLocationInRange(last.location, $0) } == true && list.contains { BlockModel.isItem(text.substring(with: $0)) }
    }

    /// Whether `block` has a blank line, a heading or nothing over it, and a
    /// blank line or nothing under it.
    private static func standsApart(_ block: NSRange, in text: NSString) -> Bool {
        let isClear = { (location: Int) in location >= text.length || BlockGaps.blankLine(at: location, in: text) != nil }
        return isClear(NSMaxRange(block)) && (block.location <= body(of: text) || isClear(block.location - 1) || isUnderHeading(block.location, in: text))
    }

    /// Where the text starts, under the properties: nothing moves over them.
    private static func body(of text: NSString) -> Int { BlockModel.frontmatter(text).map(NSMaxRange) ?? 0 }

    /// How the lines of `text` end.
    private static func newline(in text: NSString) -> String {
        let first = text.range(of: "\n", options: .literal).location
        return first != NSNotFound && first > 0 && text.character(at: first - 1) == 13 ? "\r\n" : "\n"
    }

    /// What stands apart from its neighbours or not: `block`, of an item all of its list.
    private static func extent(of block: NSRange, in text: NSString) -> NSRange {
        guard isItem(text.lineRange(for: NSRange(location: block.location, length: 0)), in: text) else { return block }
        let list = list(around: block.location, in: text)
        guard let first = list.first, let last = list.last else { return block }
        return BlockModel.trimmed(NSUnionRange(NSUnionRange(first, last), block), in: text)
    }

    /// `piece`, a block of another note, set down at the line starting at
    /// `target`: the whole text, and where the block starts in it. It goes there
    /// from the note's end, as a block of the note would (`BlockMove`).
    static func setDown(_ piece: String, at target: Int, in text: NSString) -> (text: String, start: Int) {
        let words = piece.trimmingCharacters(in: .newlines) + "\n"
        guard !BlockModel.isBlank(text as String) else { return (words, 0) }
        let over = text.hasSuffix("\n") ? text as String : (text as String) + "\n"
        let whole = over + "\n" + words as NSString, end = (over as NSString).length
        let from = NSRange(location: end + 1, length: (words as NSString).length)
        guard let move = BlockMove([from], to: target == text.length ? end : target, in: whole) else { return (whole as String, from.location) }
        let landed = whole.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
        // Set down over the last line, it leaves that one ending as it did.
        let isOpen = target < text.length && !text.hasSuffix("\n")
        return (isOpen ? landed.substring(to: landed.length - 1) : landed as String, move.landed.location)
    }

    /// A list item takes the depth of where it lands, as Tauri's block move
    /// (block-move.test.ts, "nests an item dropped among another item's
    /// children"): set before a list item it becomes that item's sibling;
    /// among lines that are no list it stands at the margin. Its own
    /// children keep their depth under it.
    static func reindented(_ piece: String, next: String?, previous: String?) -> String {
        guard itemWidth(piece) != nil else { return piece }
        let lead = { (line: String) in String(line.prefix { $0 == " " || $0 == "\t" }) }
        let own = lead(piece)
        let target: String
        if let next, itemWidth(next) != nil {
            target = lead(next)
        } else if let previous, itemWidth(previous) != nil {
            return piece
        } else {
            target = ""
        }
        guard target != own else { return piece }
        return piece.components(separatedBy: "\n").map { line in
            line.hasPrefix(own) && !line.isEmpty ? target + line.dropFirst(own.count) : line
        }.joined(separator: "\n")
    }

    private static func itemWidth(_ line: String) -> Int? {
        BlockModel.isItem(line) ? BlockModel.width(of: line) : nil
    }

    /// Where items set down at `target` go: those that land between a list and
    /// the words under it end the list, over the break that keeps the two apart.
    private static func listEnd(before target: Int, for blocks: [NSRange], in text: NSString) -> Int {
        let isItem = { (location: Int) in BlockModel.isItem(text.substring(with: text.lineRange(for: NSRange(location: location, length: 0)))) }
        guard target < text.length, !isItem(target), blocks.allSatisfy({ isItem($0.location) }),
              let gap = BlockGaps.blankLine(at: target - 1, in: text), gap.location > 0, isItem(gap.location - 1) else { return target }
        return gap.location
    }

    /// Whether the line over `location` is a heading: what follows one
    /// starts there, with or without a blank line between.
    private static func isUnderHeading(_ location: Int, in text: NSString) -> Bool {
        location > 0 && BlockModel.isHeading(text.substring(with: text.lineRange(for: NSRange(location: location - 1, length: 0))))
    }

    // MARK: Indent

    /// The block at `block` one step deeper (`step` > 0) or shallower, its
    /// children and blank lines included (blank lines stay blank). `unit`
    /// is the note's indent; `caret` follows its line.
    static func indent(_ block: NSRange, by step: Int, unit: String, caret: Int, in text: NSString) -> Move {
        let edits = shifts(ofEachLineIn: block, by: step, unit: unit, in: text)
        // Lines starting at or before the caret move it with their indent.
        let moved = moved(caret + 1, by: edits) - 1
        let whole = merged(edits, in: text) ?? (NSRange(location: block.location, length: 0), "")
        return Move(range: whole.range, replacement: whole.replacement, caret: max(block.location, moved))
    }

    /// The list items `lines` reach, each with all that is under it, wherever
    /// `lines` end. Code at the margin holds none, whatever it says.
    static func items(in lines: NSRange, of text: NSString, fences: [NSRange]) -> [NSRange] {
        let walks = LazyWalks()
        return BlockModel.blocks(in: lines, of: text) { line in
            guard isItem(line, in: text), !fences.contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
            return BlockModel.block(at: line, in: text, fences: fences, walks: walks)
        }
    }

    /// Whether `line` is a list item; `- - -` is a divider.
    static func isItem(_ line: NSRange, in text: NSString) -> Bool {
        let words = text.substring(with: line)
        return BlockModel.isItem(words) && !EditorSyntax.isRule(words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What moves all that `lines` reach one step deeper (`step` > 0) or
    /// shallower together, in text order: `steps`, for lines selected as words.
    /// Lines all inside a code block move as code. Nil when nothing in them has
    /// a level. `lines` are then all that moved with them, too.
    static func shifts(of lines: NSRange, by step: Int, unit: String, in text: NSString, fences: [NSRange], shut: [NSRange] = []) -> (lines: NSRange, edits: [Edit])? {
        if isCode(lines, in: text, fences: fences) { return (lines, codeShifts(of: lines, by: step, in: text)) }
        let steps = steps(of: [lines], by: step, unit: unit, in: text, fences: fences, shut: shut), reached = reach(lines, shut: shut)
        if steps.edits.isEmpty, items(in: reached, of: text, fences: fences).isEmpty { return nil }
        return (NSRange(location: reached.location, length: max(NSMaxRange(reached), steps.end) - reached.location), steps.edits)
    }

    /// `lines` with the sections of the titles among them that are folded shut
    /// (`shut`, each from its title on): what is out of sight goes with its title.
    private static func reach(_ lines: NSRange, shut: [NSRange]) -> NSRange {
        shut.reduce(lines) { NSLocationInRange($1.location, $0) ? NSUnionRange($0, $1) : $0 }
    }

    /// Whether `shifts` finds something to move. Asked on every change of the
    /// selection, so it stops at the first.
    static func canShift(_ lines: NSRange, by step: Int, in text: NSString, fences: [NSRange]) -> Bool {
        if isCode(lines, in: text, fences: fences) { return !codeShifts(of: lines, by: step, in: text).isEmpty }
        return canStep([lines], by: step, in: text, fences: fences)
    }

    /// Code steps by a tab in, and by a tab or four spaces out.
    private static func codeShifts(of lines: NSRange, by step: Int, in text: NSString) -> [Edit] {
        shifts(ofEachLineIn: lines, by: step, unit: step > 0 ? "\t" : "    ", in: text)
    }

    /// Whether `lines` are all inside one code block. Never with its marks:
    /// moved, they would open or close nothing.
    private static func isCode(_ lines: NSRange, in text: NSString, fences: [NSRange]) -> Bool {
        fences.contains { fence in
            fence.location < lines.location && NSMaxRange(lines) <= NSMaxRange(fence)
                && !(NSMaxRange(lines) == NSMaxRange(fence) && BlockModel.isClosed(fence, in: text))
        }
    }

    /// What one step does to a selection.
    struct Steps {
        /// The blocks that move, in text order, with those that came out along with one.
        var blocks: [NSRange] = []
        /// In text order too.
        var edits: [Edit] = []
        /// Where the last that came out ends: it stays selected.
        var end = 0
    }

    /// One step in or out for all that `ranges` reach (blocks picked whole, or
    /// lines) and what the titles in them hide (`shut`). An item moves by the
    /// note's `unit` with what is under it, or as the blocks beside it; any other block goes under the item
    /// above it, or comes out from under its own (`UnderItem`). `lead` is how
    /// much of a line's indent an open page hides: no level of its own. A
    /// bullet folded shut opens for what goes in.
    static func steps(of ranges: [NSRange], by step: Int, unit: String, in text: NSString, fences: [NSRange], shut: [NSRange] = [],
                      lead: (_ line: NSRange) -> Int = { _ in 0 }) -> Steps {
        let under = UnderItem(text, fences: fences)
        var steps = Steps(), opened: Set<Int> = []
        let open = { (home: NSRange) in
            guard opened.insert(home.location).inserted, let marker = shutMarker(on: home, in: text) else { return }
            // (What went in deeper can stand between the bullet and the block.)
            let at = steps.edits.firstIndex { $0.range.location > marker.location } ?? steps.edits.endIndex
            steps.edits.insert((marker, "-"), at: at)
        }
        var moves: [UnderItem.Step] = []
        under.eachStep(of: ranges.map { reach($0, shut: shut) }, by: step, lead: lead) { moves.append($0); return true }
        // Items that go in with other blocks stand level with them: one step out takes all back.
        let shared = Set(moves.compactMap { if case .into(_, let home) = $0 { home.location } else { nil } })
        for moved in moves {
            switch moved {
            case .item(let block, let home):
                if let home { open(home) }
                steps.blocks.append(block)
                if let home, shared.contains(home.location) {
                    steps.edits += under.into(block, under: home)
                } else {
                    steps.edits += (step < 0 ? under.out(ofItem: block, lead: lead) : nil)
                        ?? shifts(ofEachLineIn: block, by: step, unit: unit, in: text, lead: lead)
                }
            case .into(let block, let home):
                open(home)
                steps.blocks.append(block)
                steps.edits += under.into(block, under: home)
            case .out(let rest, let holder):
                steps.end = NSMaxRange(rest)
                steps.blocks += BlockModel.blocks(in: rest, of: text) { BlockGaps.isBlank(text, $0) ? nil : BlockModel.block(at: $0, in: text, fences: fences) }
                steps.edits += under.out(rest, of: holder)
            }
        }
        return steps
    }

    /// Whether `steps` moves something. Asked on every change of the selection:
    /// it stops at the first block, and walks none in a note with no list, where
    /// nothing goes under an item or comes out of one. `lead` as in `steps`.
    static func canStep(_ ranges: [NSRange], by step: Int, in text: NSString, fences: [NSRange], lead: (_ line: NSRange) -> Int = { _ in 0 }) -> Bool {
        guard text.range(of: #"(?m)^[^\S\n]*([-*+]|\d+\.) "#, options: .regularExpression).length > 0 else { return false }
        var isFound = false
        UnderItem(text, fences: fences).eachStep(of: ranges, by: step, lead: lead) { _ in
            isFound = true
            return false
        }
        return isFound
    }

    /// Whether the block that starts with `line` moves on its own: an item goes
    /// in only under one above it, any other block as in `steps`.
    static func canStep(blockAt line: NSRange, by step: Int, in text: NSString, fences: [NSRange]) -> Bool {
        guard isItem(line, in: text) else { return canStep([line], by: step, in: text, fences: fences) }
        return step > 0 ? BlockModel.canIndent(line, in: text) : isSetIn(line, in: text)
    }

    /// The `+` of a bullet folded shut on `line`; nil on any other line.
    private static func shutMarker(on line: NSRange, in text: NSString) -> NSRange? {
        guard BlockModel.isFoldedBullet(text.substring(with: line)), let item = NoteLine(line, in: text).item else { return nil }
        return NSRange(location: item.own.location, length: 1)
    }

    /// Whether `line` starts with an indent, past its first `lead` characters.
    static func isSetIn(_ line: NSRange, after lead: Int = 0, in text: NSString) -> Bool {
        let start = line.location + lead
        return start < NSMaxRange(line) && [32, 9].contains(text.character(at: start))
    }

    /// What moves every line of `range` one step, blank ones aside; `lead` as
    /// in `steps`.
    static func shifts(ofEachLineIn range: NSRange, by step: Int, unit: String, in text: NSString,
                       lead: (_ line: NSRange) -> Int = { _ in 0 }) -> [Edit] {
        BlockModel.blocks(in: range, of: text) { $0 }.compactMap { line in
            let hidden = lead(line), start = line.location + hidden
            let words = text.substring(with: NSRange(location: start, length: line.length - hidden))
            if BlockModel.isBlank(words) { return nil }
            if step > 0 { return (NSRange(location: start, length: 0), unit) }
            let gone = outdent(of: words, unit: unit)
            return gone > 0 ? (NSRange(location: start, length: gone), "") : nil
        }
    }

    /// How many characters `line` loses one step out: a tab, or the spaces of
    /// the note's `unit` as far as it has them.
    static func outdent(of line: String, unit: String) -> Int {
        line.hasPrefix("\t") ? 1 : min(unit == "\t" ? 2 : unit.count, line.prefix { $0 == " " }.count)
    }

    // MARK: Duplicate, delete, copy

    /// Where a copy of `block` goes (right after it) and the text to insert.
    /// A table's or a callout's copy keeps a blank line between: right under
    /// the first, the second would read as more of it. So does one of a block
    /// that stands apart, not of an item. Ids are not copied
    /// (`PageBlocks.copied`).
    static func duplicate(_ block: NSRange, in text: NSString) -> (at: Int, text: String) {
        var copy = PageBlocks.copied(text.substring(with: block), in: text)
        let first = text.lineRange(for: NSRange(location: block.location, length: 0))
        let runsOn = EditorSyntax.table(text, first) != nil || EditorSyntax.callout(text, first) != nil
        let end = NSMaxRange(block), under = BlockGaps.blankLine(at: end, in: text)
        let isApart = !isItem(first, in: text) && (under != nil || end == text.length && BlockGaps.blankLine(at: block.location - 1, in: text) != nil)
        if !copy.hasSuffix("\n") { copy = "\n" + copy }
        if runsOn || isApart { copy = "\n" + copy }
        return (NSMaxRange(block), copy)
    }

    /// The spans deleting `blocks` together removes, in order, so that no
    /// empty line stays in their place: the blocks, the blank lines between
    /// two of them, the one that parted them from their neighbours, and at
    /// the end of a note with no final newline, the newline before them.
    static func removals(of blocks: [NSRange], in text: NSString) -> [NSRange] {
        let blocks = joined(blocks)
        let between = zip(blocks, blocks.dropFirst())
            .map { NSRange(location: NSMaxRange($0), length: $1.location - NSMaxRange($0)) }
            .filter { BlockGaps.isBlank(text, $0) }
        var gone = joined(joined(blocks + between).map { span in BlockGaps.spare(around: span, in: text).map { NSUnionRange($0, span) } ?? span })
        if let last = gone.last, NSMaxRange(last) == text.length, last.location > 0, !text.hasSuffix("\n") {
            gone[gone.count - 1] = NSRange(location: last.location - 1, length: last.length + 1)
        }
        return gone
    }

    /// `ranges` in order, those that touch as one.
    static func joined(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { spans, range in
            if let last = spans.last, range.location <= NSMaxRange(last) {
                spans[spans.count - 1] = NSUnionRange(last, range)
            } else {
                spans.append(range)
            }
        }
    }

    /// The Markdown Copy puts on the clipboard for the selected blocks, in order.
    static func markdown(of blocks: [NSRange], in text: NSString) -> String {
        WholeLines.outdented(blocks.sorted { $0.location < $1.location }.map { text.substring(with: $0) }.joined())
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `block` as it lands at the end of another note (Tauri's appendBlock):
    /// at the margin, whatever it was nested under, and a blank line after
    /// what is there, so it joins no paragraph, list or page.
    static func landing(_ block: String, after target: String) -> String {
        let root = block.prefix { $0 == " " || $0 == "\t" }
        let lines = block.trimmingCharacters(in: .newlines).components(separatedBy: "\n").map { line in
            line.hasPrefix(root) ? String(line.dropFirst(root.count)) : line
        }
        let isBlank = target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let gap = isBlank || target.range(of: #"\n[ \t]*\n[ \t]*$"#, options: .regularExpression) != nil ? "" : "\n"
        return gap + lines.joined(separator: "\n") + "\n"
    }

    // MARK: Date

    /// Date (block-action "Date"): the line becomes a to-do due `day`
    /// (`YYYY-MM-DD`): its marker turns into `- [ ] `, a date it has is
    /// replaced, else `[[day]]` goes at its end, before a trailing `^id`.
    static func dated(_ line: NSRange, day: String, in text: NSString) -> Edit {
        var content = text.substring(with: line)
        if content.hasSuffix("\n") { content.removeLast() }
        let range = NSRange(location: line.location, length: (content as NSString).length)
        let indent = String(content.prefix { $0 == " " || $0 == "\t" })
        var rest = String(content.dropFirst(indent.count))
        if rest.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) == nil {
            if let marker = rest.range(of: #"^([-*+] |\d+\. |> ?|#{1,6} )"#, options: .regularExpression) { rest.removeSubrange(marker) }
            rest = "- [ ] " + rest
        }
        if let existing = rest.range(of: #"\[\[\d{4}-\d{2}-\d{2}\]\]"#, options: .regularExpression) {
            rest.replaceSubrange(existing, with: "[[\(day)]]")
            return (range, indent + rest)
        }
        // Before a trailing `^id`, which stays last on the line.
        let at = rest.range(of: #"\s\^[A-Za-z0-9-]+\s*$"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
        let before = rest[..<at]
        let lead = before.hasSuffix(" ") || before.isEmpty ? "" : " "
        rest.insert(contentsOf: "\(lead)[[\(day)]]", at: at)
        return (range, indent + rest)
    }

    // MARK: Copy link

    /// "Copy link to line" (copy-block-link.ts): the `^id` to append to the
    /// block's first line, a callout's last, when it has none (nil when it has
    /// one: only that line changes, one undo step) and the `[[note#^id]]` to
    /// copy. nil for a code fence or a table, which have no line of their own to name.
    static func linkToLine(_ line: NSRange, note stem: String, in text: NSString, fences: [NSRange]? = nil) -> (append: (at: Int, text: String)?, link: String)? {
        var head = BlockModel.head(of: line, in: text, fences: fences)
        // An id after `> [!NOTE]` would be the callout's title: its last line
        // takes it, unless that is the title, a code fence or a table row.
        if let callout = EditorSyntax.callout(text, head) {
            head = text.lineRange(for: NSRange(location: NSMaxRange(callout.block) - 1, length: 0))
            guard head.location > callout.block.location,
                  text.substring(with: head).range(of: #"^[ \t>]*(```|\|)"#, options: .regularExpression) == nil else { return nil }
        }
        let fences = fences ?? BlockModel.fences(in: text)
        guard head.length > 0, !fences.contains(where: { NSLocationInRange(head.location, $0) }),
              EditorSyntax.table(text, head) == nil else { return nil }
        var content = text.substring(with: head)
        if content.hasSuffix("\n") { content.removeLast() }
        let ensured = BlockIds.ensured(content)
        let append = ensured.append.map { (at: head.location + (content as NSString).length, text: $0) }
        return (append, "[[\(stem)#^\(ensured.id)]]")
    }

    // MARK: Turn into

    /// What starts a block of its own right under a quote, with no blank line between.
    static let startsBlock = #"^[ \t]*(#{1,6} |[-*+] |1\. |```)"#

    /// A line's marker (`# `, `- [ ] `, `- `, `1. `, `> `) after its indent,
    /// with the title's marks of an item that is one (`- ## `).
    static let markerPattern = #"^(#{1,6} |(?:[-*+] \#(TaskMarks.box) |[-*+] |\d+\. )(?:#{1,6} )?|> ?)"#

    /// The edit that gives `line` the marker `prefix` in place of the one it
    /// had, keeping its text; a list keeps its depth, a heading, quote or
    /// paragraph (`keepIndent` false) moves to the margin, unless it is under
    /// an item: there it stays. An item that holds something, made a heading,
    /// still holds it: `- ## Plan`; as another kind of item it stays a title.
    /// The slash menu's block kinds, and Turn
    /// into on any block but a callout (`turned`).
    static func retyped(_ line: NSRange, prefix: String, keepIndent: Bool = true, in text: NSString) -> Edit {
        var lineText = line.length > 0 ? text.substring(with: line) : ""
        if lineText.hasSuffix("\n") { lineText.removeLast() }
        let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        let rest = lineText.dropFirst(indent.count)
        let marker = rest.range(of: markerPattern, options: .regularExpression).map { (String(rest[$0]) as NSString).length } ?? 0
        if prefix.hasPrefix("#"), let item = titled(line, in: text) {
            let old = NSMaxRange(item)
            return (NSRange(location: old, length: line.location + (indent as NSString).length + marker - old), prefix)
        }
        if let own = NoteLine(line, in: text).listItem, let kind = NoteLine.kind(of: prefix), kind != own.kind { return remarked(line, item: prefix, in: text) }
        let range = NSRange(location: line.location, length: (indent as NSString).length + marker)
        let stays = keepIndent || !indent.isEmpty && BlockModel.item(over: line, in: text) != nil
        return (range, (stays ? indent : "") + prefix)
    }

    /// The marker of the item on `line` that stays when it is made a heading:
    /// it holds something, or is a title already.
    private static func titled(_ line: NSRange, in text: NSString) -> NSRange? {
        let read = NoteLine(line, in: text)
        guard let item = read.listItem else { return nil }
        let holds = { NSMaxRange(BlockModel.block(at: line, in: text)) > NSMaxRange(line) }
        return read.heading != nil || holds() ? item.marker : nil
    }

    /// The edit that gives the item on `line` the mark `item` (`- [x] `; none
    /// takes it off), its words as they are: a title stays one.
    static func remarked(_ line: NSRange, item mark: String, in text: NSString) -> Edit {
        guard let item = NoteLine(line, in: text).item else { return (NSRange(location: line.location, length: 0), "") }
        let lead = NSRange(location: line.location, length: item.own.location - line.location)
        return (NSUnionRange(lead, item.own), text.substring(with: lead) + mark)
    }

    /// The edit that turns `block` into a code block: its lines, markers
    /// and depth gone, inside a ``` fence.
    static func fenced(_ block: NSRange, in text: NSString) -> Edit {
        // A callout's code is what it holds, without its `[!NOTE]`.
        let (body, newline) = opened(block, in: text).map { ($0.lines, $0.newline) } ?? lines(of: block, in: text)
        let lines = body.map { line -> String in
            let rest = line.drop { $0 == " " || $0 == "\t" }
            let words = rest.range(of: markerPattern, options: .regularExpression).map { rest[$0.upperBound...] } ?? rest
            // Words opening with ``` would end the fence: their marker stays before them.
            return String(words.hasPrefix("```") ? rest : words)
        }
        return (block, "```\n" + lines.joined(separator: "\n") + "\n```" + (newline ? "\n" : ""))
    }

    /// The edits, in text order, that turn `blocks` (in text order) into code:
    /// neighbours (`runs`) share one fence, a callout gets its own. What holds
    /// a table, a card or code already stays: it would lose what it is.
    static func fenced(from blocks: [NSRange], in text: NSString) -> [Edit] {
        let plain = blocks.filter { block in
            let inside = (opened(block, in: text)?.lines ?? lines(of: block, in: text).lines).joined(separator: "\n") as NSString
            guard BlockModel.fences(in: inside).isEmpty else { return false }
            var line = NSRange(location: 0, length: 0)
            while NSMaxRange(line) < inside.length {
                line = inside.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
                if BlockModel.atom(at: line, in: inside, fences: []) != nil { return false }
            }
            return true
        }
        let callouts = plain.filter { opened($0, in: text) != nil }
        let others = runs(of: plain, in: text).map { $0.reduce($0[0], NSUnionRange) }
        return (callouts + others).sorted { $0.location < $1.location }.map { fenced($0, in: text) }
    }

    /// The edit that opens the code block `fence` back into its lines, as they are.
    static func unfenced(_ fence: NSRange, in text: NSString) -> Edit {
        var (lines, newline) = self.lines(of: fence, in: text)
        lines.removeFirst()
        // (One still open runs to the note's end, with no fence to drop.)
        if BlockModel.isClosed(fence, in: text) { lines.removeLast() }
        return (fence, lines.joined(separator: "\n") + (newline ? "\n" : ""))
    }

    // MARK: Numbered lists

    /// What an edit did to the items it is about: moved them past others,
    /// changed their level, or wrote them.
    enum ListChange { case moved, shifted, written }

    /// Numbered items count by position, as Tauri's ordered lists do: each
    /// depth of the list around `location` counts up from its first item's
    /// number (a nested list from 1). `start` keeps a top-level list's first
    /// number from before a move. The edits run in text order; apply them
    /// last to first.
    static func renumbered(around location: Int, in text: NSString, start: Int? = nil) -> [(range: NSRange, number: String)] {
        counted(list(around: location, in: text), around: [location], in: text, start: start)
    }

    /// `renumbered` for every list the blocks starting at `starts` (in text
    /// order) are in, after a `change` to them.
    static func renumbered(around starts: [Int], after change: ListChange = .moved, in text: NSString) -> [(range: NSRange, number: String)] {
        var end = 0
        return starts.flatMap { start -> [(range: NSRange, number: String)] in
            guard start >= end else { return [] }
            let lines = list(around: start, in: text)
            // (Right under a list, a paragraph finds that list again.)
            guard let last = lines.last, NSMaxRange(last) > end else { return [] }
            end = NSMaxRange(last)
            return counted(lines, around: starts, after: change, in: text)
        }
    }

    /// The number the list around `location` starts with, when it has one.
    static func firstNumber(around location: Int, in text: NSString) -> Int? {
        list(around: location, in: text).first.flatMap { Int(text.substring(with: $0).drop { $0 == " " || $0 == "\t" }.prefix(while: \.isNumber)) }
    }

    /// The lines of the list `location` is in or right under, none when there is
    /// none: its items and what is set in under them, the blank lines between
    /// included. Words at the margin end it. A code block is one line here.
    static func list(around location: Int, in text: NSString, fences: [NSRange]? = nil) -> [NSRange] {
        guard text.length > 0 else { return [] }
        let fences = fences ?? BlockModel.fences(in: text)
        let line = { (at: Int) -> NSRange in
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            // A fence read before the last key may end inside a line: whole lines, or the walk stalls there.
            return fences.first { NSLocationInRange(line.location, $0) }.map { NSUnionRange($0, line) } ?? line
        }
        let isInList = { (line: NSRange) -> Bool in
            isSetIn(line, in: text) || BlockModel.isItem(text.substring(with: line))
        }
        var first = line(min(location, text.length - 1))
        if !isInList(first) {
            guard first.location > 0 else { return [] }
            first = line(first.location - 1)
            guard isInList(first) else { return [] }
        }
        var above: [NSRange] = [], below = [first], blank: [NSRange] = []
        while case let start = (blank.last ?? above.last ?? first).location, start > 0 {
            let next = line(start - 1)
            if BlockGaps.isBlank(text, next) { blank.append(next); continue }
            guard isInList(next) else { break }
            above += blank + [next]
            blank = []
        }
        blank = []
        while case let end = NSMaxRange(blank.last ?? below[below.count - 1]), end < text.length {
            let next = line(end)
            if BlockGaps.isBlank(text, next) { blank.append(next); continue }
            guard isInList(next) else { break }
            below += blank + [next]
            blank = []
        }
        return above.reversed() + below
    }

    /// The numbers of a list's `lines` that don't count on, and what they become.
    /// After a blank line an item written `1.` starts a count of its own; of
    /// moved ones only when the count before it starts at 1 too: else the move
    /// put it there. One at `places` was just written and counts on; one whose
    /// level changed leaves its number there, and starts at 1 with none to go on from.
    private static func counted(_ lines: [NSRange], around places: [Int], after change: ListChange = .moved, in text: NSString,
                                start: Int? = nil) -> [(range: NSRange, number: String)] {
        let widths = lines.map { BlockModel.width(ofLine: $0, in: text) }
        let top = widths.compactMap { $0 }.min() ?? 0
        var counts: [Int: (next: Int, first: Int)] = [:]
        var edits: [(range: NSRange, number: String)] = []
        var isAfterBlank = false, start = start
        let isPlace = { (line: NSRange) in places.contains { NSLocationInRange($0, line) || $0 == text.length && $0 == NSMaxRange(line) } }
        for (line, width) in zip(lines, widths) {
            guard let width else { isAfterBlank = true; continue }
            defer { isAfterBlank = false }
            counts = counts.filter { $0.key <= width }
            let words = text.substring(with: line)
            // Numbers in an item's code are its own.
            if BlockModel.fenceMark(words) != nil { continue }
            guard let marker = words.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else {
                if BlockModel.isItem(words) { counts[width] = nil }
                continue
            }
            let digits = words[marker].drop { $0 == " " || $0 == "\t" }
            let own = Int(digits) ?? 1
            if isAfterBlank, own == 1, let count = counts[width], count.first == 1 || change != .moved && !isPlace(line) { counts[width] = nil }
            // A nested list starts at 1, but words of an item can start with any
            // number (`1999. It rained`).
            let isKept = width == top ? change != .shifted || line == lines[0] || !isPlace(line) : isAfterBlank && !isPlace(line)
            let number = counts[width]?.next ?? (width == top ? start : nil) ?? (isKept || digits.count > 3 ? own : 1)
            if width == top { start = nil }
            counts[width] = (number + 1, counts[width]?.first ?? own)
            if number != own {
                let length = (String(digits) as NSString).length
                edits.append((NSRange(location: line.location + (String(words[marker]) as NSString).length - length, length: length), "\(number)"))
            }
        }
        return edits
    }

    /// What sets in the lines under the item on `line` as far as `inset`, where
    /// the words of its new marker start, when it has a text of its own there:
    /// less set in, other Markdown apps read that text out of the item.
    static func settled(under line: NSRange, inset: Int, in text: NSString, fences: [NSRange]) -> [Edit] {
        let block = BlockModel.block(at: line, in: text, fences: fences)
        let rest = NSRange(location: NSMaxRange(line), length: max(0, NSMaxRange(block) - NSMaxRange(line)))
        let loose = BlockModel.blocks(in: rest, of: text) { $0 }.first { under in
            !BlockGaps.isBlank(text, under) && BlockGaps.isBlank(text, text.lineRange(for: NSRange(location: under.location - 1, length: 0)))
                && !BlockModel.isItem(text.substring(with: under))
        }
        guard let loose, let width = BlockModel.width(ofLine: loose, in: text), width < inset else { return [] }
        return shifts(ofEachLineIn: rest, by: 1, unit: String(repeating: " ", count: inset - width), in: text)
    }

    /// The edits that turn `blocks` (in text order) into items counting from
    /// 1, neighbours (`runs`) in one count, on from the list they join. A
    /// callout opens back into its lines (`turned`); atoms and items with a
    /// number stay. Blocks with a number written in their words become the
    /// items of that count, what is between them their text (`typedNumbers`).
    static func numbered(_ blocks: [NSRange], in text: NSString) -> [Edit] {
        let heads = blocks.map { text.lineRange(for: NSRange(location: $0.location, length: 0)) }
        if heads.contains(where: { TypedNumber($0, in: text)?.isItem == false }) {
            let lines = blocks.flatMap { BlockModel.blocks(in: $0, of: text) { $0 } }
            if let typed = typedNumbers(lines, in: text) { return typed }
        }
        var places: [Int: Int] = [:]
        for run in runs(of: blocks, in: text) {
            for (index, block) in run.enumerated() { places[block.location] = index + 1 }
        }
        let fences = BlockModel.fences(in: text)
        return zip(blocks, heads).flatMap { block, line -> [Edit] in
            guard PageBlocks.isTitle(line, in: text) || text.range(of: #"^[ \t]*\d+\. "#, options: .regularExpression, range: line).location == NSNotFound,
                  BlockModel.atom(at: line, in: text, fences: fences) == nil else { return [] }
            let number = "\(places[block.location] ?? 1). ", words = text.substring(with: line)
            let head = turned(block, into: number, keepIndent: true, in: text)
            return [head] + (BlockModel.isItem(words) ? settled(under: line, inset: BlockModel.width(of: words) + number.count, in: text, fences: fences) : [])
        }
    }
}
