import Foundation

/// One pass over a note's characters for the lines that decide how other
/// lines look: headings, fences, the properties' `---`, callout heads and
/// pages. The walks that need them (a heading's section, the blocks, the
/// outline) read these few lines instead of every line of a long note, which
/// cost several milliseconds on each key.
struct NoteScan {
    /// Those lines, first to last.
    private(set) var lines: [NSRange] = []
    /// Some line starts a list item.
    private(set) var hasListItem = false
    /// Some line holds `[!`, a callout's head.
    private(set) var hasCallout = false

    init(_ text: NSString) {
        let length = text.length
        guard length > 0 else { return }
        let c = UnsafeMutablePointer<unichar>.allocate(capacity: length)
        defer { c.deallocate() }
        text.getCharacters(c, range: NSRange(location: 0, length: length))
        var i = 0
        while i < length {
            let start = i
            let first = c[i]
            // A `#` counts under an indent too: a title in an item's text.
            var marks = Self.firstWord(c, length, i) == 35 || first == 96 && Self.run(c, length, i) || first == 45 && Self.run(c, length, i) // # ``` ---
            if !hasListItem { hasListItem = Self.startsItem(c, length, i) }
            while i < length {
                let unit = c[i]
                // Below the brackets only a line's end matters.
                if unit < 91 {
                    if unit == 10 || unit == 13 { break }
                } else if unit == 91, i + 1 < length, c[i + 1] == 33 { // [!
                    marks = true
                    hasCallout = true
                } else if unit == 94, i + 1 < length, c[i + 1] == 112 { // ^p, a page's id
                    marks = true
                } else if unit == 0x85 || unit == 0x2028 || unit == 0x2029 {
                    break
                }
                i += 1
            }
            if marks { lines.append(text.lineRange(for: NSRange(location: start, length: 0))) }
            i += 1
        }
    }

    /// The same lines after an edit that added or took none of them.
    mutating func move(_ moved: (NSRange) -> NSRange) { lines = lines.map(moved) }

    /// The first character of a line that is no space, 0 on a blank one.
    private static func firstWord(_ c: UnsafeMutablePointer<unichar>, _ length: Int, _ start: Int) -> unichar {
        var i = start
        while i < length, c[i] == 32 || c[i] == 9 { i += 1 }
        return i < length ? c[i] : 0
    }

    private static func run(_ c: UnsafeMutablePointer<unichar>, _ length: Int, _ i: Int) -> Bool {
        i + 2 < length && c[i + 1] == c[i] && c[i + 2] == c[i]
    }

    /// `- `, `* `, `+ `, `1. ` or `1) ` after any indent.
    private static func startsItem(_ c: UnsafeMutablePointer<unichar>, _ length: Int, _ start: Int) -> Bool {
        var i = start
        while i < length, c[i] == 32 || c[i] == 9 { i += 1 }
        guard i < length else { return false }
        if c[i] == 45 || c[i] == 42 || c[i] == 43 { return i + 1 < length && (c[i + 1] == 32 || c[i + 1] == 9) }
        let digits = i
        while i < length, (48...57).contains(c[i]) { i += 1 }
        // The ordered-list parser accepts Unicode digits. For a non-ASCII
        // digit or a surrogate pair let it decide instead of skipping lists.
        if i < length, c[i] > 127 {
            guard let scalar = Unicode.Scalar(c[i]) else { return true }
            return CharacterSet.decimalDigits.contains(scalar) || CharacterSet.whitespaces.contains(scalar)
        }
        return i > digits && i + 1 < length && (c[i] == 46 || c[i] == 41) && (c[i + 1] == 32 || c[i + 1] == 9)
    }
}
