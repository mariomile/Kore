import Foundation

/// The marks and links in a cell, each with the words it goes around.
struct CellPairs {
    private let pairs: [InlinePairs.Pair]

    init(in cell: NSRange, of text: NSString) {
        let found = InlinePairs(in: cell, of: text)
        let names = EditorSyntax.wiki.matches(in: text as String, range: cell).map { name in
            InlinePairs.Pair(whole: name.range, words: name.range(at: name.range(at: 2).location == NSNotFound ? 1 : 2))
        }
        pairs = found.links + found.marks.values.joined() + names
    }

    /// The place outside the marks that `offset` is right inside of.
    func out(of offset: Int) -> Int {
        var place = offset
        while let pair = pairs.first(where: { NSMaxRange($0.words) == place && $0.words.length > 0 }) { place = NSMaxRange(pair.whole) }
        guard place == offset else { return place }
        while let pair = pairs.first(where: { $0.words.location == place && $0.words.length > 0 }) { place = pair.whole.location }
        return place
    }

    /// The delete of `range`: marks go with the last of their words, and one
    /// whose words are not all deleted stays.
    func deleting(_ range: NSRange, in text: NSString) -> TableKeys.Edit {
        var gone = range
        while let pair = pairs.first(where: { gone.holds($0.words) && !gone.holds($0.whole) }) { gone = NSUnionRange(gone, pair.whole) }
        let kept = pairs.filter { !gone.holds($0.whole) }
        let closing = kept.map { NSRange(location: NSMaxRange($0.words), length: NSMaxRange($0.whole) - NSMaxRange($0.words)) }
        let opening = kept.map { NSRange(location: $0.whole.location, length: $0.words.location - $0.whole.location) }
        func written(_ marks: [NSRange]) -> String {
            marks.filter { gone.holds($0) }.sorted { $0.location < $1.location }.map(text.substring).joined()
        }
        let closes = written(closing), opens = written(opening)
        return TableKeys.Edit(range: gone, text: closes + opens, caret: gone.location + (closes as NSString).length)
    }
}
