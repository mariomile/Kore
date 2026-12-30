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
        // Changed above and below it: its own line, the nearest of its kind.
        let lines = before.split(separator: 10, omittingEmptySubsequences: false)
        if let row = lines.firstIndex(where: { offset <= $0.endIndex }) {
            let same = after.split(separator: 10, omittingEmptySubsequences: false).enumerated().filter { $0.element == lines[row] }
            if let line = same.min(by: { abs($0.offset - row) < abs($1.offset - row) })?.element {
                return next.wholeCaret(at: line.startIndex + offset - lines[row].startIndex)
            }
        }
        return next.wholeCaret(at: min(offset, after.count - tail))
    }

    /// Where the line that starts at `start` of `old` starts in `new`: past
    /// lines written right over it, and where they were when it is gone. An
    /// empty line goes with the words under it.
    static func line(_ start: Int, from old: String, to new: String) -> Int {
        let lines = NoteMerge.lines(old), now = NoteMerge.lines(new)
        let first = NoteMerge.lines((old as NSString).substring(to: start)).count - 1
        let row = lines[first...].firstIndex { !$0.isEmpty } ?? first
        var moved = row
        for hunk in LineDiff.hunks(lines, now) where hunk.start <= row {
            // One of the lines changed: the one that took its turn.
            guard hunk.end <= row else { moved -= max(0, row - hunk.start - hunk.lines.count); break }
            moved += hunk.lines.count - (hunk.end - hunk.start)
        }
        let end = now.prefix(max(0, moved - (row - first))).reduce(0) { $0 + $1.utf16.count + 1 }
        return min(end, (new as NSString).length)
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
