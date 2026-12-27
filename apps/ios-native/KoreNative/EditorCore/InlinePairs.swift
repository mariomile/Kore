import Foundation

/// The marks, links and code of one line's words, or of one cell's: what a
/// new mark joins, and what it must never cut in two.
struct InlinePairs {
    struct Pair {
        /// Its marks included.
        let whole: NSRange
        /// The words between its marks.
        let words: NSRange

        func isCut(by range: NSRange) -> Bool {
            NSIntersectionRange(whole, range).length > 0 && !range.holds(whole) && !words.holds(range)
        }
    }

    private(set) var marks: [InlineFormat: [Pair]] = [:]
    /// The links written out, which show words of their own.
    let links: [Pair]
    /// Links by name, addresses, pictures, footnotes and comments: one piece each.
    let solid: [NSRange]
    /// Those of them that show no words: pictures, footnotes and comments.
    private let silent: [NSRange]
    /// A `\` with the character after it, one piece too: a mark put between
    /// them would be plain.
    private let escapes: [NSRange]

    /// What `place`, a line's words or a cell's, holds. A piece once read is
    /// blanked for what is read after it, as the page draws them: comments and
    /// pictures, code, links, addresses, then the marks. Those right around
    /// `selected` count too where the page reads none (`around`).
    init(in place: NSRange, of text: NSString, selecting selected: NSRange? = nil) {
        // One blank for each piece: a star inside is never a mark.
        let line = NSMutableString(string: text.substring(with: place))
        func blank(_ range: NSRange) {
            line.replaceCharacters(in: range, with: String(repeating: "\u{FFFC}", count: range.length))
        }
        // The look for `sign` spares most lines the pattern.
        func matches(_ pattern: NSRegularExpression, _ sign: String) -> [NSTextCheckingResult] {
            guard sign.isEmpty || line.range(of: sign, options: .literal).location != NSNotFound else { return [] }
            return pattern.matches(in: line as String, range: NSRange(location: 0, length: place.length))
        }
        func placed(_ range: NSRange) -> NSRange { NSRange(location: place.location + range.location, length: range.length) }
        let selected = selected.map { NSRange(location: $0.location - place.location, length: $0.length) }
        func pairs(_ kind: InlineFormat, _ patterns: [(NSRegularExpression, String)]) -> [NSRange] {
            let read = patterns.flatMap { matches($0.0, $0.1) }.map(\.range)
            guard let own = selected.flatMap({ Self.around($0, kind, read, in: line) }) else { return read }
            // A pair that takes one of these marks for its own is none.
            let mark = kind.rawValue.count, words = NSRange(location: own.location + mark, length: own.length - mark * 2)
            return read.filter { NSIntersectionRange($0, own).length == 0 || words.holds($0) } + [own]
        }
        let comments = Self.outOfWords(in: place, of: text)
        comments.forEach { blank(NSRange(location: $0.location - place.location, length: $0.length)) }
        // A cell's `\|` is one even in code.
        let pipes = matches(Self.pipe, "\\").map(\.range)
        var found: [InlineFormat: [NSRange]] = [.code: pairs(.code, [(EditorSyntax.code, "`")])]
        found[.code]?.forEach(blank)
        let links = matches(EditorSyntax.link, "[")
        links.forEach { blank(NSRange(location: NSMaxRange($0.range(at: 1)), length: NSMaxRange($0.range) - NSMaxRange($0.range(at: 1)))) }
        func pieces(_ pattern: NSRegularExpression, _ sign: String) -> [NSRange] {
            let found = matches(pattern, sign).map(\.range)
            found.forEach(blank)
            return found.map(placed)
        }
        let names = pieces(EditorSyntax.wiki, "[["), footnotes = pieces(NoteMarks.footnote, "[^")
        let addresses = pieces(LinkLooks.plain, "<") + pieces(EditorSyntax.bareURL, "://")
        self.links = links.map { Pair(whole: placed($0.range), words: placed($0.range(at: 1))) }
        silent = comments + footnotes
        solid = silent + names + addresses
        escapes = (pipes + matches(Self.escape, "\\").map(\.range)).map(placed)
        for (kind, patterns) in Self.patterns { found[kind] = pairs(kind, patterns) }
        for (kind, wholes) in found {
            let mark = kind.rawValue.count
            marks[kind] = wholes.map { Pair(whole: placed($0), words: placed(NSRange(location: $0.location + mark, length: $0.length - mark * 2))) }
        }
    }

    private static let patterns: [(InlineFormat, [(NSRegularExpression, String)])] = [
        (.bold, [(EditorSyntax.bold, "")]),
        (.italic, [(EditorSyntax.italic, "*"), (EditorSyntax.underscored, "_")]),
        (.strike, [(EditorSyntax.strike, "~~")]), (.highlight, [(EditorSyntax.highlight, "==")]),
    ]
    private static let pipe = try! NSRegularExpression(pattern: #"\\\|"#)
    private static let escape = try! NSRegularExpression(pattern: #"\\\S"#)

    /// `kind`'s marks right around the words selected, whether or not the page
    /// reads them as a pair: in a word (`o*n*e`), or around words that hold the
    /// mark themselves (`==if a==b==`), they are still what the last press put
    /// there. Over several lines one of them may be selected too. Nil when they
    /// belong to a pair on each side of the words.
    private static func around(_ selected: NSRange, _ kind: InlineFormat, _ read: [NSRange], in line: NSString) -> NSRange? {
        let mark = kind.rawValue as NSString, sign = mark.character(at: 0)
        func run(from place: Int, _ step: Int, in range: Range<Int>) -> Int {
            var at = place
            while range.contains(at), line.character(at: at) == sign { at += step }
            return abs(at - place)
        }
        func isPlain(_ place: Int) -> Bool { place > 0 && line.character(at: place - 1) == 92 }
        let all = 0..<line.length, inside = selected.location..<NSMaxRange(selected)
        let opened = run(from: selected.location, 1, in: inside), closed = run(from: NSMaxRange(selected) - 1, -1, in: inside)
        guard opened == 0 || closed == 0, opened + closed < selected.length else { return nil }
        let words = NSRange(location: selected.location + opened, length: selected.length - opened - closed), end = NSMaxRange(words)
        let before = run(from: words.location - 1, -1, in: all), after = run(from: end, 1, in: all), both = min(before, after)
        // `***words***` is bold and italic, `**words**` only bold.
        guard kind == .italic ? both % 2 == 1 : both >= mark.length, !isPlain(words.location - before), !isPlain(end),
              !(read.contains { NSMaxRange($0) == words.location } && read.contains { $0.location == end }) else { return nil }
        return NSRange(location: words.location - mark.length, length: words.length + mark.length * 2)
    }

    /// The pictures and the comments in `place`: they show, or hide, no words.
    static func outOfWords(in place: NSRange, of text: NSString) -> [NSRange] {
        let pictures = text.range(of: "![", options: .literal, range: place).location == NSNotFound ? []
            : ImageAtoms.embedPattern.matches(in: text as String, range: place).map(\.range)
        return pictures + NoteMarks.comments(in: text, place)
    }

    /// The words of `range`, without a mark at its edge whose other half is
    /// not in it, nor the spaces there. Nil when nothing else is.
    func words(in range: NSRange, of text: NSString) -> NSRange? {
        var words = range, size = 0
        while words.length != size {
            size = words.length
            for pair in links + marks.values.joined() where !words.holds(pair.whole) {
                let opening = NSRange(location: pair.whole.location, length: pair.words.location - pair.whole.location)
                let closing = NSRange(location: NSMaxRange(pair.words), length: NSMaxRange(pair.whole) - NSMaxRange(pair.words))
                for mark in [opening, closing] where NSIntersectionRange(mark, words).length > 0 {
                    if words.location >= mark.location { words = NSRange(location: NSMaxRange(mark), length: max(0, NSMaxRange(words) - NSMaxRange(mark))) }
                    else if NSMaxRange(words) <= NSMaxRange(mark) { words.length = mark.location - words.location }
                }
            }
            words = EditorSyntax.words(ofCell: words, in: text)
            guard words.length > 0 else { return nil }
        }
        return words
    }

    /// Whether every word of `range` has `kind`'s marks. A link's address and
    /// what shows no words don't count beside words that do.
    func holds(_ kind: InlineFormat, over range: NSRange, in text: NSString) -> Bool {
        let written = written(in: range, of: text)
        var shown = written
        silent.forEach { shown.remove(integersIn: Range($0)!) }
        links.forEach { Self.take($0, from: &shown) }
        return !written.isEmpty && (marks[kind] ?? []).reduce(into: shown.isEmpty ? written : shown) { $0.remove(integersIn: Range($1.words)!) }.isEmpty
    }

    /// The places in `range` that are no space and no mark.
    private func written(in range: NSRange, of text: NSString) -> IndexSet {
        marks.values.joined().reduce(into: IndexSet(range.location..<NSMaxRange(range)).filteredIndexSet { ![32, 9].contains(text.character(at: $0)) }) {
            Self.take($1, from: &$0)
        }
    }

    /// Takes what stands around `pair`'s words out of `places`.
    private static func take(_ pair: Pair, from places: inout IndexSet) {
        places.remove(integersIn: pair.whole.location..<pair.words.location)
        places.remove(integersIn: NSMaxRange(pair.words)..<NSMaxRange(pair.whole))
    }

    /// `grown`, or `range` when only marks were added to it.
    func shown(_ grown: NSRange, from range: NSRange, in text: NSString) -> NSRange {
        written(in: grown, of: text) == written(in: range, of: text) ? range : grown
    }

    /// `range` grown until it cuts nothing in two but `kind`'s own pairs.
    /// With `isLeaving`, the pairs inside those are left whole too.
    func whole(_ range: NSRange, for kind: InlineFormat?, isLeaving: Bool = false) -> NSRange {
        let own = kind.flatMap { marks[$0] } ?? []
        var others = links + marks.filter { $0.key != kind && $0.key != .code }.values.joined()
        var solid = solid
        // Code shows its stars, so a mark goes around it; words in code take none.
        if kind != .code { solid += (marks[.code] ?? []).map(\.whole) }
        others += (solid + escapes).map { Pair(whole: $0, words: NSRange(location: $0.location, length: 0)) }
        var grown = range, size = 0
        while grown.length != size {
            size = grown.length
            for pair in others where pair.isCut(by: grown) || isLeaving && NSIntersectionRange(pair.whole, grown).length > 0
                && !grown.holds(pair.whole) && own.contains(where: { $0.words.holds(pair.whole) }) {
                grown = NSUnionRange(grown, pair.whole)
            }
        }
        return grown
    }
}

extension NSRange {
    /// Whether all of `other` is in it.
    func holds(_ other: NSRange) -> Bool { location <= other.location && NSMaxRange(other) <= NSMaxRange(self) }
}
