import Foundation

/// Bold, italic, strike, code and highlight are the Markdown around the
/// words (`**`, `*`, `~~`, `` ` ``, `==`): one function wraps a selection in
/// its marks, or takes them off when they are already there, the way Craft's
/// format bar and Cmd+B behave. Pure, so the bar, the edit menu and the
/// keyboard share it and tests pin it.
enum InlineFormat: String, CaseIterable {
    case bold = "**", italic = "*", strike = "~~", code = "`", highlight = "=="

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .highlight: "Highlight"
        }
    }

    var icon: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .highlight: "Highlight"
        }
    }

    /// One edit: replace `range` with `text`, then select `selection`.
    struct Edit: Equatable {
        let range: NSRange
        let text: String
        let selection: NSRange
    }

    /// Toggles `self` on the selection. An empty selection takes the word
    /// under the caret, or between words opens an empty pair with the caret
    /// inside it.
    func toggle(in text: NSString, selection: NSRange) -> Edit {
        let mark = rawValue as NSString
        var sel = selection
        if sel.length == 0, let word = Self.word(in: text, at: sel.location) { sel = word }
        // Leave spaces and the line break outside the marks: `** word**` is not bold.
        while sel.length > 0, Self.isSpace(text.character(at: sel.location)) { sel = NSRange(location: sel.location + 1, length: sel.length - 1) }
        while sel.length > 0, Self.isSpace(text.character(at: NSMaxRange(sel) - 1)) { sel.length -= 1 }
        // A line's own syntax (`## `, `- `, `> `, `- [ ] `) stays outside the
        // marks: a whole selected heading reads `## **Title**`, never `**## Title**`.
        if sel.length > 0 {
            let line = text.lineRange(for: NSRange(location: sel.location, length: 0))
            let lead = text.substring(with: line) as NSString
            let prefix = lead.range(of: #"^[ \t]*(#{1,6} |> |([-*+]|\d+[.)]) (\#(TaskMarks.box) )?)+"#, options: .regularExpression)
            let end = line.location + (prefix.location == NSNotFound ? 0 : prefix.length)
            if sel.location < end, NSMaxRange(sel) > end { sel = NSRange(location: end, length: NSMaxRange(sel) - end) }
        }

        if sel.length == 0 {
            let pair = (rawValue + rawValue)
            return Edit(range: sel, text: pair, selection: NSRange(location: sel.location + mark.length, length: 0))
        }
        // Marks just outside the selection: take them off.
        if marked(text, before: sel.location, after: NSMaxRange(sel)) {
            let outer = NSRange(location: sel.location - mark.length, length: sel.length + mark.length * 2)
            return Edit(range: outer, text: text.substring(with: sel), selection: NSRange(location: outer.location, length: sel.length))
        }
        // The selection holds its own marks: take those off.
        let inner = text.substring(with: sel) as NSString
        if inner.length > mark.length * 2, marked(inner, before: mark.length, after: inner.length - mark.length) {
            let words = inner.substring(with: NSRange(location: mark.length, length: inner.length - mark.length * 2))
            return Edit(range: sel, text: words, selection: NSRange(location: sel.location, length: (words as NSString).length))
        }
        return Edit(range: sel, text: rawValue + (inner as String) + rawValue, selection: NSRange(location: sel.location + mark.length, length: sel.length))
    }

    /// Whether the selection already reads this way (the bar shows the
    /// tool as on, and a tap takes the marks off).
    func isApplied(in text: NSString, selection: NSRange) -> Bool {
        guard selection.length > 0, NSMaxRange(selection) <= text.length else { return false }
        let mark = rawValue as NSString
        if marked(text, before: selection.location, after: NSMaxRange(selection)) { return true }
        let inner = text.substring(with: selection) as NSString
        return inner.length > mark.length * 2 && marked(inner, before: mark.length, after: inner.length - mark.length)
    }

    /// Whether `self`'s mark closes in on `start..<end`: for `*` and `**`
    /// the run of stars decides (`***word***` is both, `**word**` only bold).
    private func marked(_ text: NSString, before start: Int, after end: Int) -> Bool {
        let mark = rawValue as NSString
        guard start >= mark.length, end + mark.length <= text.length,
              text.substring(with: NSRange(location: start - mark.length, length: mark.length)) == rawValue,
              text.substring(with: NSRange(location: end, length: mark.length)) == rawValue else { return false }
        guard self == .bold || self == .italic else { return true }
        func run(_ from: Int, _ step: Int) -> Int {
            var n = 0, i = from
            while i >= 0, i < text.length, text.character(at: i) == 42 { n += 1; i += step }
            return n
        }
        let left = run(start - 1, -1), right = run(end, 1)
        return self == .bold ? min(left, right) >= 2 : min(left, right) % 2 == 1
    }

    /// The link around the selection: `[words](url)` with the address given,
    /// else with the caret where the address goes.
    static func link(in text: NSString, selection: NSRange, address: String?) -> Edit {
        var sel = selection
        if sel.length == 0, let word = word(in: text, at: sel.location) { sel = word }
        let words = text.substring(with: sel)
        if let address {
            let made = "[\(words)](\(address))"
            return Edit(range: sel, text: made, selection: NSRange(location: sel.location + (made as NSString).length, length: 0))
        }
        let made = "[\(words)]()"
        return Edit(range: sel, text: made, selection: NSRange(location: sel.location + (made as NSString).length - 1, length: 0))
    }

    /// The link an address pasted over selected words makes of them. Nil over a
    /// line's marker or more lines: there it takes their place.
    static func pastedLink(_ address: String, over selection: NSRange, in text: NSString) -> Edit? {
        guard selection.length > 0, selection.location >= NoteLine(at: selection.location, in: text).words else { return nil }
        let words = text.substring(with: selection)
        return words.contains("\n") || words.contains("]") ? nil : link(in: text, selection: selection, address: address)
    }

    /// The word the caret touches, if any (letters, digits, `'`, `-`).
    static func word(in text: NSString, at offset: Int) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < text.length, let scalar = Unicode.Scalar(text.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "-"
        }
        var start = offset, end = offset
        while isWord(start - 1) { start -= 1 }
        while isWord(end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 10 }
}
