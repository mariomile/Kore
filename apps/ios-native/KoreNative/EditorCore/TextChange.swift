import Foundation

/// The one stretch of whole lines that turns a text into another.
struct TextChange {
    let range: NSRange
    let string: String

    init(from old: String, to new: String) {
        let a = old as NSString, b = new as NSString
        let x = Array(old.utf16), y = Array(new.utf16)
        let most = min(x.count, y.count)
        var start = 0
        while start < most, x[start] == y[start] { start += 1 }
        // Back to where that line starts, in both texts alike.
        while start > 0, x[start - 1] != 10 { start -= 1 }
        var tail = 0
        while tail < most - start, x[x.count - 1 - tail] == y[y.count - 1 - tail] { tail += 1 }
        // And what stays after it starts a line, again in both.
        let startsLine = { (text: [UInt16], at: Int) in at == 0 || text[at - 1] == 10 }
        while tail > 0, !(startsLine(x, x.count - tail) && startsLine(y, y.count - tail)) { tail -= 1 }
        range = NSRange(location: start, length: a.length - tail - start)
        string = b.substring(with: NSRange(location: start, length: b.length - tail - start))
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

    /// Where a caret at `offset` of `old` stands once another writer made it
    /// `new`: by the words it stood by, and never inside an emoji, where the
    /// next key would cut it in two.
    static func caret(_ offset: Int, from old: String, to new: String) -> Int {
        let before = Array(old.utf16), after = Array(new.utf16), next = new as NSString
        let shorter = min(before.count, after.count)
        var head = 0
        while head < shorter, before[head] == after[head] { head += 1 }
        if offset <= head { return next.wholeCaret(at: offset) }
        var tail = 0
        while tail < shorter - head, before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
        if before.count - offset <= tail { return next.wholeCaret(at: offset + after.count - before.count) }
        // Changed above and below it: its own line, as far along it.
        let lines = NoteMerge.lines(old), now = NoteMerge.lines(new)
        let line = before[..<offset].count { $0 == 10 }, found = row(line, of: lines, in: now)
        guard found.isThere else { return next.wholeCaret(at: min(offset, after.count - tail)) }
        return next.wholeCaret(at: start(ofRow: found.row, in: now) + min(offset - start(ofRow: line, in: lines), now[found.row].utf16.count))
    }

    /// The same for a selection: the words between its two ends.
    static func selection(_ range: NSRange, from old: String, to new: String) -> NSRange {
        let start = caret(range.location, from: old, to: new)
        return NSRange(location: start, length: range.length == 0 ? 0 : max(0, caret(NSMaxRange(range), from: old, to: new) - start))
    }

    /// Where the line that starts at `start` of `old` starts in `new`: past
    /// lines written right over it, and where they were when it is gone. An
    /// empty line goes with the words under it.
    static func line(_ start: Int, from old: String, to new: String) -> Int {
        let lines = NoteMerge.lines(old), now = NoteMerge.lines(new)
        let first = NoteMerge.lines((old as NSString).substring(to: start)).count - 1
        let row = lines[first...].firstIndex { !$0.isEmpty } ?? first
        return self.start(ofRow: Self.row(row, of: lines, in: now).row - (row - first), in: now)
    }

    /// The same for a line that is still there, its words changed or not; nil
    /// when it was taken out.
    static func lineThere(_ start: Int, from old: String, to new: String) -> Int? {
        let lines = NoteMerge.lines(old), now = NoteMerge.lines(new)
        let found = row(NoteMerge.lines((old as NSString).substring(to: start)).count - 1, of: lines, in: now)
        return found.isThere ? self.start(ofRow: found.row, in: now) : nil
    }

    /// The row of `now` that row `row` of `lines` is, or the one after where it was.
    private static func row(_ row: Int, of lines: [String], in now: [String]) -> (row: Int, isThere: Bool) {
        var moved = row
        for hunk in LineDiff.hunks(lines, now) where hunk.start <= row {
            guard hunk.end <= row else {
                // One of the lines changed: the one that took its turn.
                let past = row - hunk.start - hunk.lines.count
                return (moved - max(0, past), past < 0)
            }
            moved += hunk.lines.count - (hunk.end - hunk.start)
        }
        return (moved, true)
    }

    private static func start(ofRow row: Int, in lines: [String]) -> Int {
        let before = lines.prefix(max(0, row)).reduce(0) { $0 + $1.utf16.count + 1 }
        return row < lines.count ? before : max(0, before - 1)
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
