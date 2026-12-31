import Foundation

/// What a key does to a note, the one set of rules the iPhone and the Mac
/// editors share: the note's text, the selection and the key go in, the edits
/// and the new selection come out. A view only carries them out.
///
/// The text stays the Markdown file. Which line a block break is, and what
/// keeps the page still under the caret, is `BlockGaps`; what a block is,
/// `BlockModel`. Saved posts, pictures and pages are the views' own, before a
/// key gets here. Foundation only.
enum NoteKeys {
    typealias Edit = PostBlock.Edit

    enum Key: Equatable {
        case enter
        /// Shift-Return: a new line in the same block.
        case lineBreak
        case type(String)
        /// What the system would delete: a Backspace, a forward delete, a word, the selection.
        case delete(NSRange)
        case tab
        case backtab
        /// Numbered list, from the bar or its shortcut.
        case numbered
        /// A pick of the slash menu, over the `/query` that found it.
        case pick(NotePick, over: NSRange)
    }

    /// The substitution the last key made (`->` to `→`), which Backspace puts back.
    struct Substitution: Equatable {
        let range: NSRange
        let original: String
    }

    struct Page {
        var text: NSString
        var selection: NSRange
        /// Settings > Writing: Return at the end of a heading starts a bullet.
        var isBulletAfterHeading = true
        /// Settings > Writing: `--` becomes a long dash.
        var joinsDashes = false
        var substitution: Substitution?
        /// One level of a list, when `text` is a part of the note.
        var indentUnit: String?
        /// The sections folded shut, each from its title on, which Tab moves
        /// whole; for a Return at the end of a closed page's title, that page,
        /// which it goes after.
        var shut: [NSRange] = []
        /// Dividers, pictures and cards are one thing for the keys beside them
        /// (`DrawnLine`). Not on the Mac: with its Markdown in sight they are
        /// text, and only its view knows what it draws (`SolidBlocks`).
        var keepsThingsWhole = false
    }

    struct Outcome: Equatable {
        /// In the order they are made, each in the text the ones before it left.
        var edits: [Edit]
        var selection: NSRange
        var substitution: Substitution?

        /// With `numbers` (in text order, places in `text`, what the edits
        /// leave) written in one more edit, whatever their count: a view does
        /// all of its work after each.
        func counting(_ numbers: [Edit], in text: NSString) -> Outcome {
            let written: [BlockOps.Edit] = numbers.map { ($0.range, $0.text) }
            guard let whole = BlockOps.merged(written, in: text) else { return self }
            var done = self
            let start = BlockOps.moved(selection.location, by: written)
            done.selection = NSRange(location: start, length: BlockOps.moved(NSMaxRange(selection), by: written) - start)
            done.edits.append(Edit(range: whole.range, text: whole.replacement, caret: start))
            return done
        }
    }

    /// What `key` does on `page`; nil when it does just what a plain text view
    /// does with it. No edits and the same selection means the key does nothing.
    static func press(_ key: Key, on page: Page) -> Outcome? {
        guard let (outcome, numbers, text) = act(key, on: page) else { return nil }
        return outcome.counting(numbers, in: text)
    }

    /// `press` before the list counts on: the numbers it changes stand in
    /// `text`, the page as the edits leave it.
    static func act(_ key: Key, on page: Page) -> (outcome: Outcome, numbers: [Edit], text: NSString)? {
        var draft = Draft(page)
        let isDone = switch key {
        case .enter: draft.enter()
        case .lineBreak: draft.lineBreak()
        case .type(let typed): draft.type(typed)
        case .delete(let range): draft.delete(range)
        case .tab: draft.tab(back: false)
        case .backtab: draft.tab(back: true)
        case .numbered: draft.number()
        case .pick(let pick, let query): draft.pick(pick, over: query)
        }
        return isDone ? (draft.outcome, draft.numbers, draft.text) : nil
    }
}

/// A key being carried out: the note as its edits leave it so far.
private struct Draft {
    typealias Edit = NoteKeys.Edit

    private(set) var text: NSString
    private(set) var selection: NSRange
    private let isBulletAfterHeading: Bool
    private let joinsDashes: Bool
    private let undoable: NoteKeys.Substitution?
    private let ownUnit: String?
    private let shut: [NSRange]
    private let keepsThingsWhole: Bool
    private var isCounted = false
    private var isShifted = false
    private(set) var outcome: NoteKeys.Outcome

    init(_ page: NoteKeys.Page) {
        text = page.text
        selection = page.selection
        isBulletAfterHeading = page.isBulletAfterHeading
        joinsDashes = page.joinsDashes
        undoable = page.substitution
        ownUnit = page.indentUnit
        shut = page.shut
        keepsThingsWhole = page.keepsThingsWhole
        outcome = NoteKeys.Outcome(edits: [], selection: page.selection)
    }

    private var caret: Int { selection.location }
    private var indentUnit: String { ownUnit ?? BlockModel.indentUnit(text) }

    private mutating func select(_ range: NSRange) {
        selection = range
        outcome.selection = range
    }

    /// One that only moves the caret is no edit.
    private mutating func apply(_ edit: Edit) {
        if edit.range.length > 0 || !edit.text.isEmpty {
            text = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
            outcome.edits.append(edit)
        }
        select(NSRange(location: edit.caret, length: 0))
    }

    private mutating func write(_ string: String, over range: NSRange) {
        apply(Edit(range: range, text: string, caret: range.location + (string as NSString).length))
    }

    /// The lists around the caret or the selection count on, once the key is done.
    var numbers: [Edit] {
        guard isCounted else { return [] }
        let lists = selection.length == 0 ? [caret]
            : BlockOps.items(in: text.lineRange(for: selection), of: text, fences: BlockModel.fences(in: text)).map(\.location)
        return BlockOps.renumbered(around: lists, after: isShifted ? .shifted : .written, in: text).map { Edit(range: $0.range, text: $0.number, caret: $0.range.location) }
    }

    // MARK: Return

    mutating func enter() -> Bool {
        if goesUnderThing() { return enter() }
        clearSelection()
        substitute(TypingRules.atReturn, typing: "")
        // A caret in a link's hidden end never splits the link.
        let end = BlockGaps.returnCaret(at: caret, in: text)
        if end != caret { select(NSRange(location: end, length: 0)) }
        if leaveCode() || leaveCard() { return true }
        var line = NoteLine(at: caret, in: text)
        // Nor does one before a line's `^id` take the id off its words.
        if caret == line.id?.location, !line.isLiteral {
            select(NSRange(location: line.end, length: 0))
            line = NoteLine(at: caret, in: text)
        }
        if closeCode(line) { return true }
        if let nested = nesting(ofCode: line) {
            // Its spaces are out of sight: the new line of code has them too.
            caret <= NSMaxRange(nested.lead) ? pushDown(line) : apply(BlockGaps.returning(at: caret, in: text, lead: nested.indent))
            return true
        }
        if !line.isLiteral, leaveTable(line) || moveHeadingDown(line) || leaveHeading(line) || nextItem(line) || nextItemText(line) { return true }
        apply(BlockGaps.returning(at: caret, in: text))
        return true
    }

    /// Return after the mark that opens a code block closes it too, with an
    /// empty line in it for the caret: left open, all the note under it is code.
    private mutating func closeCode(_ line: NoteLine) -> Bool {
        let written = text.substring(with: NSRange(location: line.range.location, length: line.end - line.range.location))
        guard caret == line.end, let fence = BlockModel.fenceLine(written), BlockModel.opensUnclosed(line.range, in: text) else { return false }
        let start = "\n" + fence.indent
        apply(Edit(range: NSRange(location: caret, length: 0), text: start + start + fence.mark, caret: caret + (start as NSString).length))
        return true
    }

    /// The third Return at the end of a code block leaves it: the two empty
    /// lines go, then as Return does at the closing fence's end.
    private mutating func leaveCode() -> Bool {
        let line = NoteLine(at: caret, in: text)
        guard line.range.location > 0, BlockGaps.isBlank(text, line.range), case let start = text.lineRange(for: newline(before: line.range.location)).location,
              BlockGaps.isBlank(text, NSRange(location: start, length: line.range.location - start)),
              let fence = BlockModel.fences(in: text).first(where: { NSLocationInRange(caret, $0) && $0.location < start }) else { return false }
        let closing = text.lineRange(for: NSRange(location: NSMaxRange(line.range), length: 0))
        guard NSMaxRange(closing) == NSMaxRange(fence), BlockModel.isClosed(fence, in: text), !BlockGaps.isBlank(text, closing) else { return false }
        let close = text.substring(with: closing).trimmingCharacters(in: .newlines), end = closing.location + (close as NSString).length
        let under = BlockGaps.returning(at: end, in: text, lead: nesting(ofCode: line)?.indent ?? "")
        apply(Edit(range: NSRange(location: start, length: end - start), text: close + under.text, caret: under.caret - (closing.location - start)))
        return true
    }

    /// Of a line of code in an item, the whitespace that only nests it, out of
    /// sight (`ListColumns.lead`), and what a new line of that code starts with.
    private func nesting(ofCode line: NoteLine) -> (lead: NSRange, indent: String, isOpener: Bool)? {
        guard let fence = BlockModel.fences(in: text).first(where: { BlockModel.holds($0, line.range, in: text) }) else { return nil }
        let opener = BlockModel.line(at: fence.location, in: text), indent = text.substring(with: opener).prefix { $0 == " " || $0 == "\t" }
        guard !indent.isEmpty, BlockModel.item(over: opener, in: text) != nil else { return nil }
        let lead = ZoomedItem.lead(text.substring(with: line.range).utf16, room: BlockModel.width(indent))
        return (NSRange(location: line.range.location, length: lead), String(indent), opener.location == line.range.location)
    }

    /// At the very end of a saved post's card: the next item, under the card.
    private mutating func leaveCard() -> Bool {
        guard let next = BlockGaps.returnLeavingCard(at: caret, in: text) else { return false }
        write(next, over: selection)
        return true
    }

    /// A table's row stays whole: a line under the table, as at its end.
    private mutating func leaveTable(_ line: NoteLine) -> Bool {
        guard let last = EditorSyntax.table(text, line.range)?.rows.last else { return false }
        let row = NoteLine(last, in: text)
        // The note's empty last line, right under the table, is that line.
        if NSMaxRange(last) == text.length, row.end < text.length { select(NSRange(location: text.length, length: 0)) }
        else { apply(BlockGaps.returning(at: row.end, in: text)) }
        return true
    }

    /// Before a heading's first word the whole heading goes down, a line of
    /// words above it. Cut there, the title of a note was left empty.
    /// An item that is a title goes down with its marks, an empty item above it.
    private mutating func moveHeadingDown(_ line: NoteLine) -> Bool {
        guard let marker = line.heading, caret <= NSMaxRange(marker), line.end > NSMaxRange(marker) else { return false }
        guard let item = line.item else { pushDown(line); return true }
        guard caret > marker.location else { return false }
        let next = "\n" + item.next(isFolded: false)
        apply(Edit(range: NSRange(location: marker.location, length: 0), text: next, caret: caret + (next as NSString).length))
        isCounted = true
        return true
    }

    /// An empty line in the place of `line`, which goes down whole, the caret with it.
    private mutating func pushDown(_ line: NoteLine) {
        let edit = BlockGaps.returning(at: line.range.location, in: text)
        apply(Edit(range: edit.range, text: edit.text, caret: edit.caret + caret - line.range.location))
    }

    /// A title's marks go: it is plain words, where it stands.
    private mutating func takeOff(_ marks: NSRange, of line: NoteLine) {
        apply(line.item == nil ? BlockGaps.emptying(marks, marker: true, in: text) : Edit(range: marks, text: "", caret: marks.location))
    }

    private mutating func leaveHeading(_ line: NoteLine) -> Bool {
        guard caret == line.end, let marker = line.heading, caret >= NSMaxRange(marker) else { return false }
        if line.end == NSMaxRange(marker) {
            takeOff(marker, of: line)
            return true
        }
        guard line.item == nil, isBulletAfterHeading, line.hasWords(after: marker) else { return false }
        write("\n" + line.indent(upTo: marker.location) + "- ", over: selection)
        return true
    }

    /// In a list item or a quote: the next one, or out of an empty one.
    private mutating func nextItem(_ line: NoteLine) -> Bool {
        guard let item = NoteLine(line.range, upTo: caret, in: text).item else { return false }
        if line.end == NSMaxRange(item.marker) {
            leave(item)
        } else if let folded = BlockModel.returnAfterFoldedBullet(caret, in: text, shut: shut) {
            // After the lines a folded bullet or a closed page hides, which stay its own.
            apply(Edit(range: NSRange(location: folded.at, length: 0), text: folded.insert, caret: folded.caret))
        } else {
            let isFolded = item.kind == .bullet && BlockModel.bulletFoldEdit(line.range, in: text, open: true) != nil
            write("\n" + item.next(isFolded: isFolded), over: selection)
        }
        isCounted = true
        return true
    }

    /// In an item's text: a line more of it, or one level out of an empty one.
    private mutating func nextItemText(_ line: NoteLine) -> Bool {
        guard let own = ItemText(line, in: text) else { return false }
        if own.isEmpty {
            apply(BlockGaps.emptying(own.lead, marker: true, in: text))
            write(own.outer, over: selection)
        } else if caret <= NSMaxRange(own.lead) {
            pushDown(line)
        } else {
            apply(BlockGaps.returning(at: caret, in: text, lead: text.substring(with: own.lead)))
        }
        return true
    }

    /// Out of `item` one level: a nested one lifts, the outermost loses its marker.
    private mutating func leave(_ item: NoteLine.Item) {
        if item.isNested { shift(item, by: -1) } else { apply(BlockGaps.emptying(item.own, marker: true, in: text)) }
    }

    mutating func lineBreak() -> Bool {
        if goesUnderThing() { return lineBreak() }
        clearSelection()
        let line = NoteLine(at: caret, in: text)
        if !line.isLiteral, moveHeadingDown(line) { return true }
        let isInItem = line.item.map { caret >= NSMaxRange($0.marker) } ?? false
        let lead = isInItem && !line.isLiteral ? line.item?.hang ?? "" : line.indent(upTo: caret)
        write("\n" + lead, over: selection)
        return true
    }

    // MARK: Typing

    mutating func type(_ typed: String) -> Bool {
        let isOnThing = !typed.isEmpty && goesUnderThing()
        guard selection.length == 0 else {
            guard typed == "|", TableKeys.isInCell(replacing: selection, in: text) else { return overwrite(with: typed) }
            write("\\|", over: selection)
            return true
        }
        if typed == "|", TableKeys.isInCell(caret, in: text) {
            write("\\|", over: selection)
            return true
        }
        if isOnThing || keepsThingsWhole && DrawnLine.writesUnder(caret, typing: typed, in: text) {
            // (A marker Return may carry on goes with the letters, as after any Return.)
            _ = enter()
            if !type(typed) { write(typed, over: selection) }
            return true
        }
        let joined = BlockGaps.change(selection, typing: typed, selection: selection, in: text)
        if let joined { apply(joined) }
        guard typed == " " || typed == "\t" else { return joined != nil }
        let isSubstituted = substitute(TypingRules.afterSpace, typing: joined == nil ? typed : "")
        if !isSubstituted, joined == nil {
            // The space that ends a number's marker makes an item, which counts.
            guard typed == " ", endsNumber(at: caret) else { return false }
            write(typed, over: selection)
        }
        isCounted = NoteLine(at: caret, in: text).item.map { $0.kind != .quote && NSMaxRange($0.marker) == caret } ?? false
        if isCounted { settle() }
        return true
    }

    /// Whether a line's `1.` ends at `place`, with nothing before it.
    private func endsNumber(at place: Int) -> Bool {
        let start = text.lineRange(for: NSRange(location: place, length: 0)).location
        let typed = NSRange(location: start, length: place - start)
        return typed.length <= 40 && text.range(of: #"^[ \t]*\d+\.$"#, options: .regularExpression, range: typed).location != NSNotFound
            && !NoteLine(at: place, in: text).isLiteral
    }

    /// A divider, a picture or a card selected whole is not written over: the
    /// caret goes to the end of its line, where Return and letters go under it.
    private mutating func goesUnderThing() -> Bool {
        guard keepsThingsWhole, DrawnLine.holds(selection, in: text) else { return false }
        select(NSRange(location: NoteLine(at: selection.location, in: text).end, length: 0))
        return true
    }

    /// The selected words go; of whole lines the first keeps its marker.
    private mutating func clearSelection() {
        if selection.length > 0, !overwrite(with: "") { write("", over: selection) }
    }

    /// Whole lines written over (`WholeLines`), or a table's cells; false for
    /// any other selection, and for words alone, which the text view replaces by itself.
    private mutating func overwrite(with typed: String) -> Bool {
        if let edit = TableKeys.clearing(selection, typing: typed, in: text) {
            apply(edit)
            return true
        }
        guard let edit = WholeLines(selection, in: text)?.writing(typed),
              edit.range != selection || edit.text != typed else { return false }
        isCounted = isNumbered(text.lineRange(for: selection))
        apply(edit)
        return true
    }

    /// One of the typing rules on the caret's line, with `typed` at its end;
    /// never in code, in the properties or in a table's row of dashes.
    @discardableResult
    private mutating func substitute(_ rule: (String, Bool) -> TypingRules.Edit?, typing typed: String) -> Bool {
        let start = text.lineRange(for: NSRange(location: caret, length: 0)).location
        guard let edit = rule(text.substring(with: NSRange(location: start, length: caret - start)) + typed, joinsDashes),
              case let line = NoteLine(at: caret, in: text), !line.isLiteral,
              EditorSyntax.table(text, line.range)?.row != 1 else { return false }
        let from = start + edit.range.location
        write(edit.replacement, over: NSRange(location: from, length: caret - from))
        if edit.undoable {
            outcome.substitution = .init(range: NSRange(location: from, length: (edit.replacement as NSString).length), original: edit.original)
        }
        return true
    }

    // MARK: Deleting

    mutating func delete(_ range: NSRange) -> Bool {
        if selection.length == 0 {
            let isBackspace = range.length == 1 && caret == NSMaxRange(range)
            if isBackspace, let undoable, NSMaxRange(undoable.range) == caret {
                write(undoable.original, over: undoable.range)
                return true
            }
            if let edit = TableKeys.deleting(range, from: caret, in: text) {
                apply(edit)
                return true
            }
            // (A file written on Windows has two characters for a newline.)
            let isBack = isBackspace || caret == NSMaxRange(range) && text.substring(with: range) == "\r\n"
            if keepsThingsWhole, let thing = isBack ? DrawnLine.before(caret, in: text) : caret == range.location ? DrawnLine.after(caret, in: text) : nil {
                select(thing)
                return true
            }
            if isBackspace, backspace(range) { return true }
            if caret == range.location, joinNextLine(range) { return true }
        } else if range == selection, let edit = TableKeys.clearing(range, in: text) {
            apply(edit)
            return true
        }
        let kept = BlockGaps.change(range, typing: "", selection: selection, in: text)
        let joins = text.substring(with: range).contains("\n")
        // A deletion across lines of a numbered list: the rest counts on.
        guard kept != nil || joins && isNumbered(text.lineRange(for: range)) else { return false }
        apply(kept ?? Edit(range: range, text: "", caret: range.location))
        isCounted = joins
        return true
    }

    private func isNumbered(_ lines: NSRange) -> Bool {
        text.substring(with: lines).range(of: #"(^|\n)\s*\d+\. "#, options: .regularExpression) != nil
    }

    /// Forward delete at the end of a line's words: the next line's hidden
    /// marker goes with the newline.
    private mutating func joinNextLine(_ range: NSRange) -> Bool {
        let line = NoteLine(at: caret, in: text)
        if caret == line.id?.location, !line.isLiteral {
            if line.end < NSMaxRange(line.range) { _ = joinOverId(line) }
            return true
        }
        // (All of the newline, a file written on Windows has two characters.)
        let start = max(NSMaxRange(range), NSMaxRange(line.range))
        if caret == line.end, isBesideCode(line) { return true }
        guard caret == line.end, start < text.length, case let next = NoteLine(at: start, in: text),
              let hidden = next.isLiteral ? nesting(ofCode: next)?.lead : next.marker else { return false }
        write("", over: NSUnionRange(range, hidden))
        isCounted = true
        return true
    }

    /// Whether the line under `line`, past a break, opens or closes a code
    /// block: joined to the words above, it would do neither.
    private func isBesideCode(_ line: NoteLine) -> Bool {
        guard !BlockGaps.isBlank(text, line.range), let next = BlockGaps.nextLine(under: line.range, in: text),
              BlockModel.fenceMark(text.substring(with: next)) != nil else { return false }
        return BlockModel.fences(in: text).contains { fence in
            fence.location == next.location || NSMaxRange(fence) == NSMaxRange(next) && BlockModel.isClosed(fence, in: text)
        }
    }

    /// `next`, the line under `line` when not given, joins it without its
    /// marker, and what is between them goes; the `^id` that names `line`
    /// stays at its end.
    private mutating func joinOverId(_ line: NoteLine, _ next: NoteLine? = nil) -> Bool {
        let next = next ?? NoteLine(at: NSMaxRange(line.range), in: text)
        guard let id = line.id, !line.isLiteral, !next.isLiteral else { return false }
        let start = next.marker.map(NSMaxRange) ?? next.range.location
        let words = text.substring(with: NSRange(location: start, length: (next.id?.location ?? next.end) - start))
        let mark = text.substring(with: id), space = words.isEmpty || mark.hasPrefix(" ") ? "" : " "
        apply(Edit(range: NSRange(location: id.location, length: next.end - id.location), text: words + space + mark, caret: id.location))
        isCounted = true
        return true
    }

    /// Backspace, where the blocks decide what goes.
    private mutating func backspace(_ range: NSRange) -> Bool {
        let line = NoteLine(at: caret, in: text)
        if let heading = line.heading, NSMaxRange(heading) == caret, !line.isLiteral {
            takeOff(heading, of: line)
            return true
        }
        if let item = line.item(endingAt: caret), !line.isLiteral {
            leave(item)
            isCounted = true
            return true
        }
        if caret > line.range.location, let nested = nesting(ofCode: line), caret <= NSMaxRange(nested.lead) {
            let newline = newline(before: line.range.location)
            if !nested.isOpener, !staysApart(newline, leaving: nested.indent) { write("", over: NSUnionRange(newline, nested.lead)) }
            return true
        }
        if line.indent(upTo: caret).utf16.count == caret - line.range.location, let own = ItemText(line, in: text), backspace(own) { return true }
        return text.substring(with: range) == "\n" && (staysApart(range) || joinBlock(over: range, line))
    }

    /// At the start of an item's text: up to the words above, as at the margin.
    /// The item's last text, apart from them, comes out of it.
    private mutating func backspace(_ own: ItemText) -> Bool {
        let newline = newline(before: own.line.location), above = text.lineRange(for: newline)
        let isApart = BlockGaps.isBlank(text, above)
        // An empty line above goes first.
        if isApart, !BlockGaps.isBreak(above, in: text) {
            apply(Edit(range: above, text: "", caret: caret - above.length))
            return true
        }
        let end = isApart ? self.newline(before: above.location).location : newline.location
        let block = text.lineRange(for: NSRange(location: end, length: 0))
        if !own.isEmpty, isApart && own.isLast || BlockModel.atom(at: block, in: text) != nil {
            step(own.out())
            return true
        }
        apply(Edit(range: own.lead, text: "", caret: own.line.location))
        if !delete(newline) { write("", over: newline) }
        return true
    }

    /// What ends the line above the one that starts at `start`, a Windows one whole.
    private func newline(before start: Int) -> NSRange {
        let length = start > 1 && text.character(at: start - 2) == 13 ? 2 : 1
        return NSRange(location: start - length, length: length)
    }

    /// `edits`, in text order, as one, and the selection moved with its words.
    private mutating func step(_ edits: [BlockOps.Edit]) {
        guard let whole = BlockOps.merged(edits, in: text) else { return }
        let start = BlockOps.moved(selection.location + 1, by: edits) - 1, end = BlockOps.moved(NSMaxRange(selection) + 1, by: edits) - 1
        apply(Edit(range: whole.range, text: whole.replacement, caret: start))
        select(NSRange(location: start, length: end - start))
        isCounted = true
    }

    /// At the start of `line`, over the newline at `range` and a break above
    /// it, up to a block that has an `^id`: the caret and the words stop before it.
    private mutating func joinBlock(over range: NSRange, _ line: NoteLine) -> Bool {
        let gap = BlockGaps.change(range, typing: "", selection: selection, in: text)
        let block = NoteLine(at: gap?.caret ?? range.location, in: text)
        guard let id = block.id, !block.isLiteral else { return false }
        guard let gap, BlockGaps.isBlank(text, line.range) else { return joinOverId(block, line) }
        apply(gap)
        select(NSRange(location: id.location, length: 0))
        isCounted = gap.range.length > 0
        return true
    }

    /// The newline at `range` that holds the properties or code apart from what
    /// is around them stays; an empty code block goes whole, up to the `lead`
    /// of the item it is in.
    private mutating func staysApart(_ range: NSRange, leaving lead: String = "") -> Bool {
        let protected = BlockModel.protectedRanges(text)
        if let properties = protected.frontmatter, NSMaxRange(properties) == caret { return true }
        let above = text.lineRange(for: range)
        guard BlockModel.fenceMark(text.substring(with: above)) != nil else { return false }
        if let fence = protected.fences.first(where: { $0.location == above.location }) {
            let inner = text.substring(with: NSRange(location: NSMaxRange(above), length: NSMaxRange(fence) - NSMaxRange(above)))
            let lines = inner.components(separatedBy: "\n").filter { !$0.dropFirst(lead.count).isEmpty }
            if lines.count == (BlockModel.isClosed(fence, in: text) ? 1 : 0) { write(lead, over: fence) }
            return true
        }
        return protected.fences.contains { NSMaxRange($0) == caret }
    }

    // MARK: Numbered list

    /// The lines the selection reaches become items that count, or lose their
    /// numbers when all have one. Never code, the properties, a table or a page.
    mutating func number() -> Bool {
        let isOneLine = !text.substring(with: selection).contains("\n")
        let reached = numberable(isOneLine: isOneLine), walks = LazyWalks()
        guard let first = reached.first else { return true }
        // The text of an item that is selected too stays its text.
        let lines = reached.filter { line in
            BlockModel.isItem(text.substring(with: line)) || (BlockModel.item(over: line, in: text, walks: walks)?.location ?? -1) < first.location
        }
        let isOff = lines.allSatisfy { NoteLine($0, in: text).item?.kind == .number }
        if let typed = BlockOps.typedNumbers(reached, in: text) {
            isOneLine ? retype(typed) : move(selectedLines, by: typed)
            isCounted = true
        } else if isOneLine {
            guard let edit = isOff ? unnumbering(first) : numbering(first) else { return true }
            let end = NSMaxRange(selection) + (edit.text as NSString).length - edit.range.length, isCaret = selection.length == 0
            apply(edit)
            if !isCaret { select(NSRange(location: caret, length: max(0, end - caret))) }
            isCounted = true
            settle()
        } else {
            let start = BlockGaps.nextNumber(on: first, in: text)
            move(selectedLines, by: lines.enumerated().compactMap { index, line in
                if isOff { return unnumbering(line).map { ($0.range, $0.text) } }
                guard NoteLine(line, in: text).item?.kind != .number else { return nil }
                let prefix = "\(start + index). "
                let retyped = TypedNumber(line, in: text).map { ($0.head, $0.lead + prefix + $0.opener) } ?? BlockOps.retyped(line, prefix: prefix, in: text)
                let marked = BlockGaps.marking(retyped.0, with: retyped.1, in: text)
                return (marked.range, marked.text)
            })
            settle()
        }
        return true
    }

    /// All of the selection's lines; one it ends at the start of is not.
    private var selectedLines: NSRange {
        let end = NSMaxRange(selection), endsAtStart = end > selection.location && text.character(at: end - 1) == 10
        return text.lineRange(for: NSRange(location: selection.location, length: selection.length - (endsAtStart ? 1 : 0)))
    }

    /// The selected lines a number can go on: of several, those with words.
    private func numberable(isOneLine: Bool) -> [NSRange] {
        if isOneLine {
            let line = NoteLine(at: caret, in: text)
            return line.isLiteral || EmbedSyntax.pageId(text.substring(with: line.range)) != nil ? [] : [line.range]
        }
        let lines = selectedLines, protected = BlockModel.protectedRanges(text), walks = LazyWalks()
        // (Of an open page only the title stays as it is.)
        let pages = PageBlocks.all(in: text, skipping: protected).filter { NSLocationInRange($0.line.location, lines) }
        let kept = BlockModel.verbatim(protected) + pages.map(\.block)
        return BlockModel.blocks(in: lines, of: text) { line in
            BlockGaps.isBlank(text, line) || kept.contains { NSLocationInRange(line.location, $0) }
                || BlockModel.whole(at: line, in: text, fences: protected.fences, walks: walks) != nil ? nil : line
        }
    }

    private func numbering(_ line: NSRange) -> Edit? {
        guard BlockGaps.isBlank(text, line) else { return NotePick.number.edit(at: caret, in: text) }
        let retyped = BlockOps.retyped(line, prefix: "\(BlockGaps.nextNumber(on: line, in: text)). ", in: text)
        return BlockGaps.retyping(retyped.range, with: retyped.replacement, caret: caret, in: text)
    }

    private func unnumbering(_ line: NSRange) -> Edit? {
        guard let item = NoteLine(line, in: text).item else { return nil }
        return BlockGaps.retyping(NSUnionRange(item.indent, item.own), with: text.substring(with: item.indent), caret: caret, in: text)
    }

    /// `edits`, in text order, as one; the selection stays in the words, after
    /// the marker a line got.
    private mutating func retype(_ edits: [BlockOps.Edit]) {
        guard let whole = BlockOps.merged(edits, in: text) else { return }
        let places = [selection.location, NSMaxRange(selection)].map { place in
            let head = edits.last { $0.range.location <= place && place <= NSMaxRange($0.range) }
            return head.map { BlockOps.moved($0.range.location, by: edits) + ($0.replacement as NSString).length } ?? BlockOps.moved(place, by: edits)
        }
        apply(Edit(range: whole.range, text: whole.replacement, caret: places[0]))
        select(NSRange(location: places[0], length: places[1] - places[0]))
    }

    /// `edits` as one, all of `lines` selected.
    private mutating func move(_ lines: NSRange, by edits: [BlockOps.Edit]) {
        guard let whole = BlockOps.merged(edits, in: text) else { return }
        let hasNewline = text.substring(with: lines).hasSuffix("\n")
        let end = BlockOps.moved(NSMaxRange(lines), by: edits) - (hasNewline ? 1 : 0)
        // (The break over the first line can go too.)
        let first = edits.first { $0.range.location < lines.location && NSMaxRange($0.range) >= lines.location }
        let start = first?.range.location ?? lines.location
        apply(Edit(range: whole.range, text: whole.replacement, caret: start))
        select(NSRange(location: start, length: end - start))
        isCounted = true
    }

    /// A number takes more room than a dot: the text of each numbered item
    /// selected stays under its words. Under several of them it goes in for each.
    private mutating func settle() {
        let fences = BlockModel.fences(in: text)
        var gains: [Int: String] = [:]
        for line in BlockModel.blocks(in: selectedLines, of: text, block: { $0 }) {
            guard let item = NoteLine(line, in: text).listItem, item.kind == .number, let width = BlockModel.width(ofLine: line, in: text) else { continue }
            for edit in BlockOps.settled(under: line, inset: width + item.own.length, in: text, fences: fences) {
                gains[edit.range.location, default: ""] += edit.replacement
            }
        }
        step(gains.sorted { $0.key < $1.key }.map { (NSRange(location: $0.key, length: 0), $0.value) })
    }

    // MARK: The slash menu

    mutating func pick(_ pick: NotePick, over query: NSRange) -> Bool {
        write("", over: query)
        guard let edit = pick.edit(at: caret, in: text) else { return true }
        apply(edit)
        switch pick {
        case .marker, .number:
            isCounted = true
            settle()
        case .block(let block):
            if case .selecting(let words) = block.caret { select(NSRange(location: caret, length: words.length)) }
            if block.caret == .under { apply(BlockGaps.returning(at: caret, in: text)) }
        case .words: break
        }
        return true
    }

    // MARK: Tab

    /// A list item sinks under the one above or lifts, with what is under it,
    /// and any other block goes under the item above or comes out;
    /// code takes or gives a tab, a table goes cell to cell and grows a row
    /// past its last one; anywhere else nothing, never a stray tab in the words.
    mutating func tab(back: Bool) -> Bool {
        let line = NoteLine(at: caret, in: text)
        let isOneLine = !text.substring(with: selection).contains("\n")
        // Several lines of code are never written over, whatever else they hold.
        if !isOneLine, shiftLines(back: back) || line.isCode { return true }
        if line.isCode {
            if !back { write("\t", over: selection) } else { unindentCode(line) }
        } else if let table = EditorSyntax.table(text, line.range) {
            if let cell = cell(in: table.rows, back: back) { select(NSRange(location: cell, length: 0)) } else if !back { addRow(to: table.rows) }
        } else if isOneLine, let item = line.item, item.kind != .quote, back ? item.isNested : canSink(item, on: line) {
            let end = NSMaxRange(selection)
            shift(item, by: back ? -1 : 1)
            isCounted = true
            // A selection that began in the indentation gone is shorter by it.
            let moved = BlockModel.line(at: line.range.location, in: text).length - line.range.length
            select(NSRange(location: caret, length: max(0, end + moved - caret)))
        } else if isOneLine, line.listItem == nil {
            step(BlockOps.steps(of: [line.range], by: back ? -1 : 1, unit: indentUnit, in: text, fences: BlockModel.fences(in: text), shut: shut).edits)
        }
        return true
    }

    private mutating func unindentCode(_ line: NoteLine) {
        let raw = text.substring(with: line.range)
        let lead = raw.hasPrefix("\t") ? 1 : min(4, raw.prefix { $0 == " " }.count)
        guard lead > 0 else { return }
        apply(Edit(range: NSRange(location: line.range.location, length: lead), text: "", caret: max(line.range.location, caret - lead)))
    }

    /// An empty row under a table's last, the caret in its first cell.
    private mutating func addRow(to rows: [NSRange]) {
        guard let last = rows.last else { return }
        let line = NoteLine(at: last.location, in: text), raw = text.substring(with: line.range)
        let start = "\n" + raw.prefix { $0 == " " || $0 == "\t" } + "| "
        let row = start + "  |" + String(repeating: "   |", count: max(0, EditorSyntax.tableCells(text.substring(with: rows[0])).cells.count - 1))
        apply(Edit(range: NSRange(location: line.end, length: 0), text: row, caret: line.end + (start as NSString).length))
    }

    /// The start of the next cell's words, or of the one before.
    private func cell(in rows: [NSRange], back: Bool) -> Int? {
        let starts = TableKeys.words(in: rows, of: text).map(\.location)
        return back ? starts.last { $0 < caret - 1 } : starts.first { $0 > caret }
    }

    /// Whether an item stands above to sink under. A quote's lines are read
    /// one by one: `BlockModel` takes a quote for words.
    private func canSink(_ item: NoteLine.Item, on line: NoteLine) -> Bool {
        guard item.isQuoted else { return BlockModel.canIndent(line.range, in: text) }
        guard line.range.location > 0, let above = NoteLine(at: line.range.location - 1, in: text).item else { return false }
        return above.isQuoted && above.kind != .quote && above.indent.length >= item.indent.length
    }

    /// The item and what is under it, one level in or out; in a quote its line alone.
    private mutating func shift(_ item: NoteLine.Item, by step: Int) {
        isShifted = true
        if item.isQuoted {
            let isTab = item.indent.length > 0 && text.character(at: item.indent.location) == 9
            let out = isTab ? 1 : min(2, item.indent.length)
            let edit = step > 0 ? (NSRange(location: item.indent.location, length: 0), isTab ? "\t" : "  ")
                : (NSRange(location: item.indent.location, length: out), "")
            return apply(Edit(range: edit.0, text: edit.1, caret: caret + (step > 0 ? (edit.1 as NSString).length : -out)))
        }
        let line = BlockModel.line(at: caret, in: text)
        let edits = BlockOps.steps(of: [line], by: step, unit: indentUnit, in: text, fences: BlockModel.fences(in: text)).edits
        guard let whole = BlockOps.merged(edits, in: text) else { return }
        apply(Edit(range: whole.range, text: whole.replacement, caret: max(line.location, BlockOps.moved(caret + 1, by: edits) - 1)))
    }

    /// Every block the selection reaches, one level in or out, or every line of
    /// code when it holds no more; the lines stay selected, those that came out
    /// with them too, so that the other key puts all back. False when nothing
    /// in it has a level.
    private mutating func shiftLines(back: Bool) -> Bool {
        guard let (lines, edits) = BlockOps.shifts(of: text.lineRange(for: selection), by: back ? -1 : 1, unit: indentUnit, in: text,
                                                   fences: BlockModel.fences(in: text), shut: shut) else { return false }
        move(lines, by: edits)
        isShifted = true
        return true
    }
}
