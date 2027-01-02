import Foundation

/// What turns a text into another, line by line. Made once for each write: the
/// lines in the middle are compared only if something asks for them.
final class TextChange {
    /// Lines of the old text, and the words that take their place.
    struct Stretch: Equatable {
        let range: NSRange
        let string: String
    }

    /// The new text.
    let text: String
    /// The one stretch from the first line that changes to the last.
    let whole: Stretch
    var range: NSRange { whole.range }
    var string: String { whole.string }

    /// Both texts with a newline after the last line too, so every line ends in one.
    private let old: [unichar], new: [unichar]
    /// From the first line that changes to the last, in each text.
    private let changed: (old: Range<Int>, new: Range<Int>)
    /// Where each of those lines starts, and where the last one ends.
    private lazy var starts = (old: TextChange.lineStarts(in: changed.old, of: old), new: TextChange.lineStarts(in: changed.new, of: new))
    /// A note with more lines than this taken out and put in was written anew:
    /// telling them apart would keep the page waiting.
    private static let mostLines = 1_000
    /// Which of those lines took the place of which, by their rows.
    private lazy var hunks = LineDiff.rows(TextChange.lines(at: starts.old, of: old), TextChange.lines(at: starts.new, of: new), atMost: TextChange.mostLines)

    init(from before: String, to after: String) {
        let old = TextChange.units(before), new = TextChange.units(after), most = min(old.count, new.count)
        var start = 0
        while start < most, old[start] == new[start] { start += 1 }
        // Back to where that line starts, in both texts alike.
        while start > 0, old[start - 1] != 10 { start -= 1 }
        var tail = 0
        while tail < most - start, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        // And what stays after it starts a line, again in both.
        func startsLine(_ units: [unichar], _ at: Int) -> Bool { at == start || units[at - 1] == 10 }
        while tail > 0, !(startsLine(old, old.count - tail) && startsLine(new, new.count - tail)) { tail -= 1 }
        text = after
        self.old = old
        self.new = new
        changed = (old: start..<old.count - tail, new: start..<new.count - tail)
        whole = TextChange.stretch(start..<old.count - tail, to: start..<new.count - tail, old: old, new: new)
    }

    /// The same change in pieces, for lines far from each other: between two of
    /// them at least `gap` characters stay as they are. The last comes first,
    /// so each can be written where it says.
    func stretches(apart gap: Int) -> [Stretch] {
        guard min(changed.old.count, changed.new.count) > gap else { return [whole] }
        var pieces: [(old: Range<Int>, new: Range<Int>)] = []
        for hunk in hunks {
            let from = starts.old[hunk.old.lowerBound]..<starts.old[hunk.old.upperBound]
            let to = starts.new[hunk.new.lowerBound]..<starts.new[hunk.new.upperBound]
            if let last = pieces.last, from.lowerBound - last.old.upperBound < gap {
                pieces[pieces.count - 1] = (old: last.old.lowerBound..<from.upperBound, new: last.new.lowerBound..<to.upperBound)
            } else {
                pieces.append((old: from, new: to))
            }
        }
        return pieces.reversed().map { Self.stretch($0.old, to: $0.new, old: old, new: new) }
    }

    /// Where a place in the old text is in the new one.
    func moved(_ offset: Int) -> Int {
        let grown = (string as NSString).length - range.length
        return offset >= NSMaxRange(range) ? offset + grown : min(offset, NSMaxRange(range) + grown)
    }

    /// Where whole lines of the old text are in the new one; nil when the
    /// change reaches any of them.
    func moved(_ lines: NSRange) -> NSRange? {
        if NSMaxRange(lines) <= range.location || range.length == 0 && string.isEmpty { return lines }
        guard lines.location >= NSMaxRange(range) else { return nil }
        return NSRange(location: moved(lines.location), length: lines.length)
    }

    /// Where a caret at `offset` stands once another writer made the change: by
    /// the words it stood by, and never inside an emoji, where the next key
    /// would cut it in two.
    func caret(_ offset: Int) -> Int {
        let next = text as NSString, before = old.count - 1, after = new.count - 1, shorter = min(before, after)
        var head = min(changed.old.lowerBound, shorter)
        while head < shorter, head < offset, old[head] == new[head] { head += 1 }
        if offset <= head { return next.wholeCaret(at: offset) }
        var tail = min(max(0, before - changed.old.upperBound), shorter - head)
        while tail < shorter - head, old[before - 1 - tail] == new[after - 1 - tail] { tail += 1 }
        if before - offset <= tail { return next.wholeCaret(at: offset + after - before) }
        // Changed above and below it: its own line, as far along it.
        let line = Self.lineStart(offset, in: old), found = place(ofLine: line)
        guard found.isThere else { return next.wholeCaret(at: min(offset, after - tail)) }
        let end = new[found.start...].firstIndex(of: 10) ?? after
        return next.wholeCaret(at: min(found.start + offset - line, end))
    }

    /// The same for a selection: the words between its two ends.
    func selection(_ range: NSRange) -> NSRange {
        let start = caret(range.location)
        return NSRange(location: start, length: range.length == 0 ? 0 : max(0, caret(NSMaxRange(range)) - start))
    }

    /// Where the line at `offset` of the old text starts in the new one: past
    /// lines written right over it, and where they were when it is gone. An
    /// empty line goes with the words under it.
    func line(_ offset: Int) -> Int {
        let first = Self.lineStart(offset, in: old), words = old[first...].firstIndex { $0 != 10 } ?? first
        var start = place(ofLine: words).start
        for _ in first..<words where start > 0 { start = Self.lineStart(start - 1, in: new) }
        return min(start, new.count - 1)
    }

    /// The same for a line that is still there, its words changed or not; nil
    /// when it was taken out.
    func lineThere(_ offset: Int) -> Int? {
        let found = place(ofLine: Self.lineStart(offset, in: old))
        return found.isThere ? found.start : nil
    }

    /// Where the line that starts at `start` starts in the new text, or the one
    /// after where it was.
    private func place(ofLine start: Int) -> (start: Int, isThere: Bool) {
        if start < changed.old.lowerBound { return (start, true) }
        if start >= changed.old.upperBound { return (start + new.count - old.count, true) }
        guard let row = starts.old.firstIndex(of: start), let hunk = hunks.last(where: { $0.old.lowerBound <= row }) else { return (start, true) }
        if hunk.old.upperBound <= row { return (starts.new[hunk.new.upperBound + row - hunk.old.upperBound], true) }
        // One of the lines changed: the one that took its turn.
        let turn = hunk.new.lowerBound + row - hunk.old.lowerBound
        return (starts.new[min(turn, hunk.new.upperBound)], turn < hunk.new.upperBound)
    }

    private static func units(_ text: String) -> [unichar] {
        let text = text as NSString
        var units = [unichar](repeating: 10, count: text.length + 1)
        text.getCharacters(&units, range: NSRange(location: 0, length: text.length))
        return units
    }

    private static func lineStart(_ offset: Int, in units: [unichar]) -> Int {
        var start = min(max(0, offset), units.count - 1)
        while start > 0, units[start - 1] != 10 { start -= 1 }
        return start
    }

    /// A plain loop: it reads a long note whole while the page waits.
    private static func lineStarts(in range: Range<Int>, of units: [unichar]) -> [Int] {
        var starts = [range.lowerBound], at = range.lowerBound
        while at < range.upperBound {
            at += 1
            if units[at - 1] == 10 { starts.append(at) }
        }
        return starts
    }

    /// The lines between `starts`, as the bytes they are: made into strings
    /// first, a long note took half the time of a write.
    private static func lines(at starts: [Int], of units: [unichar]) -> [Data] {
        units.withUnsafeBytes { bytes in
            zip(starts, starts.dropFirst()).map { start, end in
                Data(bytes[start * MemoryLayout<unichar>.stride..<end * MemoryLayout<unichar>.stride])
            }
        }
    }

    /// The lines at `from`, made those at `to`, in the texts as they are: the
    /// last line of each has no newline there.
    private static func stretch(_ from: Range<Int>, to: Range<Int>, old: [unichar], new: [unichar]) -> Stretch {
        var start = from.lowerBound, first = to.lowerBound
        // Lines added under the last one, or taken out down to the end: the
        // last one that stays gains a newline, or loses it.
        if start == old.count || first == new.count {
            let line = lineStart(first - 1, in: new)
            start -= first - line
            first = line
        }
        if from.isEmpty, to.isEmpty { return Stretch(range: NSRange(location: start, length: 0), string: "") }
        return Stretch(range: NSRange(start..<min(from.upperBound, old.count - 1)),
                       string: String(decoding: new[first..<min(to.upperBound, new.count - 1)], as: UTF16.self))
    }
}

extension NSString {
    /// `offset` as a place a caret can stand: inside the text, and at the
    /// start of the character it would split. An offset kept from another
    /// text can be anywhere.
    func wholeCaret(at offset: Int) -> Int {
        guard offset > 0 else { return 0 }
        guard offset < length else { return length }
        return rangeOfComposedCharacterSequence(at: offset).location
    }

    /// How many lines come before the one holding `offset`.
    func lineIndex(at offset: Int) -> Int {
        let line = lineRange(for: NSRange(location: min(offset, length), length: 0)).location
        var index = 0, here = 0
        while here < line {
            here = NSMaxRange(lineRange(for: NSRange(location: here, length: 0)))
            index += 1
        }
        return index
    }

    /// Where line `index` starts, the first being 0; the end past the last one.
    func lineStart(_ index: Int) -> Int {
        var here = 0
        for _ in 0..<index where here < length { here = NSMaxRange(lineRange(for: NSRange(location: here, length: 0))) }
        return here
    }
}
