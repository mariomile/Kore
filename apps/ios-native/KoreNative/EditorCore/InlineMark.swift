import Foundation

/// One of the two marks around some words: a `**`, a `[[`, a link's `](address)`.
struct InlineMark {
    let range: NSRange
    /// Both marks and the words between them.
    let whole: NSRange
    let closes: Bool

    /// The delete of `asked` among marks that are out of sight, one rule for
    /// both editors. Marks go with the last of their words, and one whose words
    /// are not all deleted stays, against them: the spaces between go outside
    /// it, or it would be no mark. Two that would touch, one that closes and
    /// one that opens the same, are one. Nil when no letter is in `asked`.
    static func deleting(_ asked: NSRange, among marks: [InlineMark], in text: NSString) -> BlockGaps.Edit? {
        let marks = marks.sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
        var gone = letters(in: asked, among: marks)
        guard gone.length > 0 else { return nil }
        let isSpace = { (place: Int) in place >= 0 && place < text.length && text.character(at: place) == 32 }
        let ending = { (place: Int) in marks.last { NSMaxRange($0.range) == place } }, starting = { (place: Int) in marks.first { $0.range.location == place } }
        var start = gone.location, end = NSMaxRange(gone)
        while let next = ending(start)?.range.location ?? (isSpace(start - 1) ? start - 1 : nil) { start = next }
        while let next = starting(end).map({ NSMaxRange($0.range) }) ?? (isSpace(end) ? end + 1 : nil) { end = next }
        let left = marks.filter { !NSRange(start..<end).holds($0.whole) }
        for mark in marks where NSRange(start..<end).holds(mark.whole) { gone = NSUnionRange(gone, mark.range) }

        var closing = left.filter { $0.closes && gone.holds($0.range) }, opening = left.filter { !$0.closes && gone.holds($0.range) }
        let sign = { (mark: InlineMark) in text.substring(with: mark.range) }
        let before = { left.last { $0.closes && NSMaxRange($0.range) == gone.location } }, after = { left.first { !$0.closes && $0.range.location == NSMaxRange(gone) } }
        while let last = closing.last ?? before(), let first = opening.first ?? after(), sign(last) == sign(first) {
            if closing.popLast() == nil { gone = NSUnionRange(gone, last.range) }
            if opening.isEmpty { gone = NSUnionRange(gone, first.range) } else { opening.removeFirst() }
        }

        // The marks that stay right beside what goes.
        var closed = gone, opened = gone
        while opening.isEmpty, let mark = left.first(where: { $0.closes && $0.range.location == NSMaxRange(closed) }) { closed = NSUnionRange(closed, mark.range) }
        while closing.isEmpty, let mark = left.last(where: { !$0.closes && NSMaxRange($0.range) == opened.location }) { opened = NSUnionRange(opened, mark.range) }
        var closes = closing.map(sign).joined(), opens = opening.map(sign).joined(), spaces = (before: 0, after: 0)
        if !closes.isEmpty || closed != gone { while isSpace(gone.location - spaces.before - 1) { spaces.before += 1 } }
        if !opens.isEmpty || opened != gone { while isSpace(NSMaxRange(gone) + spaces.after) { spaces.after += 1 } }
        var place = gone
        // Asked with the marks after its words, the delete leaves the caret past them.
        if spaces.before > 0 || closed != gone && NSMaxRange(asked) > NSMaxRange(gone) {
            closes += text.substring(with: NSRange(NSMaxRange(gone)..<NSMaxRange(closed)))
            place = NSUnionRange(closed, NSRange(location: gone.location - spaces.before, length: 0))
        }
        if spaces.after > 0 {
            opens = text.substring(with: NSRange(opened.location..<gone.location)) + opens
            place = NSUnionRange(place, NSUnionRange(opened, NSRange(location: NSMaxRange(gone) + spaces.after, length: 0)))
        }
        let head = closes + String(repeating: " ", count: spaces.before)
        return BlockGaps.Edit(range: place, text: head + String(repeating: " ", count: spaces.after) + opens, caret: place.location + (head as NSString).length)
    }

    /// `range` without the marks at its ends, and those it cuts in two.
    private static func letters(in range: NSRange, among marks: [InlineMark]) -> NSRange {
        var start = range.location, end = NSMaxRange(range)
        while start < end, let mark = marks.first(where: { $0.range.location <= start && NSMaxRange($0.range) > start }) { start = min(NSMaxRange(mark.range), end) }
        while start < end, let mark = marks.last(where: { $0.range.location < end && NSMaxRange($0.range) >= end }) { end = max(mark.range.location, start) }
        return NSRange(start..<end)
    }
}

extension InlinePairs {
    private var pairs: [Pair] { links + names + footnotes + angled + marks.values.joined() }

    /// `InlineMark.deleting` among the marks read here.
    func deleting(_ range: NSRange, in text: NSString) -> BlockGaps.Edit? {
        InlineMark.deleting(range, among: pairs.flatMap { pair in
            [InlineMark(range: NSRange(pair.whole.location..<pair.words.location), whole: pair.whole, closes: false),
             InlineMark(range: NSRange(NSMaxRange(pair.words)..<NSMaxRange(pair.whole)), whole: pair.whole, closes: true)]
        }, in: text)
    }

    /// The place outside the marks that `offset` is right inside of.
    func out(of offset: Int) -> Int {
        var place = offset
        while let pair = pairs.first(where: { NSMaxRange($0.words) == place && $0.words.length > 0 }) { place = NSMaxRange(pair.whole) }
        guard place == offset else { return place }
        while let pair = pairs.first(where: { $0.words.location == place && $0.words.length > 0 }) { place = pair.whole.location }
        return place
    }
}
