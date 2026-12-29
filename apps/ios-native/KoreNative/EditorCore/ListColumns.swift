import Foundation

/// Where the lines of a note's lists start, one rule for the iPhone and the
/// Mac: a number, a dot or a box starts right under the words of the item that
/// holds it, and all the words of a list start at one place, the item's own
/// text and code with them. How far in the file sets a line, two spaces, four
/// or a tab, says only which item holds it.
///
/// Foundation only: text in, distances from the note's edge out.
struct ListColumns {
    /// The sizes of the page they are for.
    struct Sizes {
        /// How far right of its mark an item's words start.
        let step: CGFloat
        /// How wide a digit is, and what follows them: the dot and the gap
        /// before the words.
        let digit: CGFloat, tail: CGFloat
        /// How much further in what is in a page starts, under the words of its card.
        var page: CGFloat = 0

        /// The room a number takes. Counted in digits, not measured number by
        /// number: the words of a list move at 10, 100 and 1000 only.
        fileprivate func number(_ digits: Int) -> CGFloat { CGFloat(digits) * digit + tail }
    }

    /// From where an item starts to its dot: a round thing looks flush with
    /// the letters above it a hair in. A box starts right there.
    static let dotInset: CGFloat = 3, dotSize: CGFloat = 5

    /// A list item, or a line some item holds.
    struct Line {
        /// All of a code block, else the line.
        var range: NSRange
        /// Where its first character on the page goes: an item's mark, the
        /// item's own words.
        let start: CGFloat
        /// Where its words do; `start` on a line without a mark.
        let words: CGFloat
        /// It is in some item: the spaces it starts with only say which.
        let isHeld: Bool
        let isCode: Bool
        /// The first thing in the item that holds it.
        let isFirst: Bool

        fileprivate func looks(like other: Line) -> Bool {
            range.location == other.range.location && start == other.start && words == other.words
                && isHeld == other.isHeld && isFirst == other.isFirst
        }
    }

    /// First to last. A line in none of them starts where it is typed.
    private(set) var lines: [Line] = []
    private let step: CGFloat

    /// Before a note is read.
    init(step: CGFloat = 0) { self.step = step }

    init(_ text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange]), sizes: Sizes) {
        /// Items in a row that the same item holds, all numbers or none; a
        /// page is by itself.
        struct List { let holder: Int?, depth: Int, isNumbered: Bool, isPage: Bool; var digits: Int }
        let hasPages = sizes.page > 0 && text.range(of: "^page-", options: .literal).location != NSNotFound
        var lists: [List] = []
        var found: [(line: BlockModel.Line, holder: Int?, list: Int?, isFirst: Bool)] = []
        // The list of the item just above, blank lines aside.
        var above: Int?
        // The items a deeper line would be in, outermost first.
        var open: [(width: Int, list: Int)] = []
        BlockModel.eachLine(in: text, skipping: protected) { line in
            if line.isBlank {
                guard let holder = open.last(where: { $0.width < line.width }) else { return }
                found.append((line, holder.list, nil, false))
                return
            }
            var closed: Int?
            while let last = open.last, last.width >= line.width { closed = last.list; open.removeLast() }
            let holder = open.last?.list, isFirst = holder != nil && holder == above
            above = nil
            guard !line.isFence, let digits = Self.digits(line.range, lead: line.lead, in: text) else {
                if let holder { found.append((line, holder, nil, isFirst)) }
                return
            }
            let depth = line.width == 0 ? 0 : Self.depth(NSRange(location: line.range.location, length: line.lead - line.range.location), in: text)
            let isPage = hasPages && PageBlocks.isTitle(line.range, in: text)
            var list = lists.count
            if let closed, !isPage, !lists[closed].isPage, lists[closed].isNumbered == (digits > 0), holder != nil || lists[closed].depth == depth {
                list = closed
                lists[list].digits = max(lists[list].digits, digits)
            } else {
                lists.append(List(holder: holder, depth: depth, isNumbered: digits > 0, isPage: isPage, digits: digits))
            }
            open.append((line.width, list))
            found.append((line, holder, list, isFirst))
            above = list
        }
        // A list comes after the one that holds it.
        var places: [(start: CGFloat, words: CGFloat)] = []
        for list in lists {
            let start = list.holder.map { places[$0].words } ?? CGFloat(list.depth) * sizes.step
            places.append((start, start + (list.isPage ? sizes.step + sizes.page : max(sizes.step, list.isNumbered ? sizes.number(list.digits) : 0))))
        }
        step = sizes.step
        lines = found.map { line in
            let place = line.list.map { places[$0] } ?? line.holder.map { (places[$0].words, places[$0].words) } ?? (0, 0)
            return Line(range: line.line.range, start: place.0, words: place.1, isHeld: line.holder != nil, isCode: line.line.isFence, isFirst: line.isFirst)
        }
    }

    /// The line that starts at `location`, or the code block it is in: an
    /// item, or held by one.
    func line(at location: Int) -> Line? {
        let index = lines.firstIndex(past: { $0.range.location > location }) - 1
        guard index >= 0, case let line = lines[index] else { return nil }
        return line.range.location == location || line.isCode && location < NSMaxRange(line.range) ? line : nil
    }

    /// How many characters at the start of `line` only say which item it is
    /// in: out of sight, and no place for the caret. In a code block, as many
    /// as its opener has: the others are the code's.
    func lead(of line: NSRange, in text: NSString) -> Int {
        guard let place = self.line(at: line.location) else { return 0 }
        let room = place.isCode ? BlockModel.width(ofLine: BlockModel.line(at: place.range.location, in: text), in: text) ?? 0 : .max
        return ZoomedItem.lead(text.substring(with: line).utf16, room: room)
    }

    /// Where the item on the line at `location` starts, and its words.
    func item(at location: Int) -> (start: CGFloat, words: CGFloat) {
        let line = line(at: location), start = line?.start ?? 0
        return (start, max(line?.words ?? 0, start + step))
    }

    /// Goes along with an edit that put `edited` in the place of `replaced`
    /// characters: the lines are where the page still draws them.
    mutating func move(_ edited: NSRange, replaced: Int) {
        let end = edited.location + replaced, delta = edited.length - replaced
        lines = lines.compactMap { line in
            var moved = line
            if line.range.location > edited.location {
                guard line.range.location >= end else { return nil }
                moved.range.location += delta
            } else if edited.location < NSMaxRange(line.range) {
                moved.range.length = max(0, line.range.length + delta)
            }
            return moved
        }
    }

    /// Whether a list read again would be the same once these went along with
    /// an edit (`move`): it changed only words of one line. What it took may
    /// have ended that line, which only an item's own length tells.
    func stand(after edited: NSRange, replaced: Int, in text: NSString) -> Bool {
        let line = NoteLine(at: edited.location, in: text)
        return line.isInWords(edited) && (replaced == 0 || self.line(at: line.range.location)?.range == line.range)
    }

    /// The lines that start elsewhere now than they did in `old`, from the
    /// first to the last of them, those that are in no list now included.
    func moved(since old: ListColumns) -> NSRange? {
        var first = 0
        while first < min(lines.count, old.lines.count), lines[first].looks(like: old.lines[first]) { first += 1 }
        var end = lines.count, oldEnd = old.lines.count
        while end > first, oldEnd > first, lines[end - 1].looks(like: old.lines[oldEnd - 1]) { end -= 1; oldEnd -= 1 }
        let changed = lines[first..<end] + old.lines[first..<oldEnd]
        return changed.dropFirst().reduce(changed.first?.range) { all, line in all.map { NSUnionRange($0, line.range) } }
    }

    /// A tab or two spaces a level, for an item in no other.
    static func depth(_ indent: NSRange, in text: NSString) -> Int {
        var halves = 0
        for at in indent.location..<NSMaxRange(indent) { halves += text.character(at: at) == 9 ? 2 : 1 }
        return halves / 2
    }

    /// How many digits the number `line` starts with has, 0 for a dot or a
    /// box, nil when it is no item. A mark on its own is one just left empty.
    /// Its words start at `lead`.
    static func digits(_ line: NSRange, lead: Int, in text: NSString) -> Int? {
        let end = NSMaxRange(line)
        guard lead < end else { return nil }
        let isSpace = { (at: Int) in at < end && [32, 9].contains(text.character(at: at)) }
        let mark = text.character(at: lead)
        if [45, 42, 43].contains(mark) {
            guard isSpace(lead + 1) else { return lead + 1 == end || [10, 13].contains(text.character(at: lead + 1)) ? 0 : nil }
            return lead + 2 < end && text.character(at: lead + 2) == mark && EditorSyntax.isRule(text.substring(with: line).trimmingCharacters(in: .newlines)) ? nil : 0
        }
        var at = lead
        while at < end, (48...57).contains(text.character(at: at)) { at += 1 }
        guard at > lead, at < end, [46, 41].contains(text.character(at: at)), isSpace(at + 1) else { return nil }
        return at - lead
    }
}

private extension Array {
    /// The first index whose element is `past`, all after it being so too.
    func firstIndex(past: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if past(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
