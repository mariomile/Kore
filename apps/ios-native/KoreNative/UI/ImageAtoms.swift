import Foundation

/// Picture embeds as solid blocks, as Tauri's image node: the whole
/// `![[photo.png]]` or `![](a.png)` run is one atom, and a line may hold
/// several. The caret never stops inside one: a click or an arrow onto it
/// selects it whole, Backspace next to it selects it first, a drag takes it
/// whole, and a line of only pictures has one caret stop, after them, where
/// typing starts a new line below.
///
/// Pure rules over the text and the selection (Foundation only, no view or
/// layout), which the Mac editor calls.
enum ImageAtoms {
    struct Atom: Equatable {
        /// The embed's characters, `![[` to `]]`.
        let range: NSRange
        /// The file or address it names (`photo.png`, `assets/a%20b.png`).
        let source: String
        /// The width Obsidian's syntax asks for (`|300`).
        let width: CGFloat?
    }

    /// One embed of either shape, a note embed included (filtered by `atoms`).
    static let embedPattern = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\((?:[^()\n]++|\([^()\n]*\))+\)|!\[\[[^\]\n]+\]\]"#)

    /// The picture embeds within `range` of `text`. A note embed or a web
    /// video is not one: only names with a picture's extension.
    static func atoms(in text: NSString, range: NSRange) -> [Atom] {
        guard range.length > 0, text.range(of: "![", options: .literal, range: range).location != NSNotFound else { return [] }
        return embedPattern.matches(in: text as String, range: range).compactMap { m in
            guard let embed = ImageEmbed.read(text.substring(with: m.range)), isPicture(embed.source) else { return nil }
            return Atom(range: m.range, source: embed.source, width: embed.width)
        }
    }

    /// A picture file by its name, query and percent escapes aside.
    static func isPicture(_ source: String) -> Bool {
        let path = (source.removingPercentEncoding ?? source).components(separatedBy: "?")[0]
        return ImageEmbed.extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The line's characters without its newline.
    static func content(of line: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(line)
        while end > line.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// The pictures of a line that holds nothing else (spaces aside), in
    /// order: the line is drawn as them, one under the other. Nil otherwise.
    static func pictureLine(_ content: NSRange, in text: NSString) -> [Atom]? {
        let found = atoms(in: text, range: content)
        guard !found.isEmpty else { return nil }
        var at = content.location
        for atom in found + [Atom(range: NSRange(location: NSMaxRange(content), length: 0), source: "", width: nil)] {
            let gap = NSRange(location: at, length: atom.range.location - at)
            if gap.length > 0, text.substring(with: gap).contains(where: { !$0.isWhitespace }) { return nil }
            at = NSMaxRange(atom.range)
        }
        return found
    }

    /// The picture line holding `offset`, with its content range.
    static func pictureLine(at offset: Int, in text: NSString) -> (content: NSRange, atoms: [Atom])? {
        guard offset >= 0, offset <= text.length, text.length > 0 else { return nil }
        let line = text.paragraphRange(for: NSRange(location: min(offset, text.length), length: 0))
        let content = content(of: line, in: text)
        guard offset <= NSMaxRange(content), let atoms = pictureLine(content, in: text) else { return nil }
        return (content, atoms)
    }

    /// Where a selection may land: `proposed`, moved off any picture's
    /// inside. `previous` is the selection before, so an arrow keeps its way:
    /// from a selected picture, ← and → step to the next stop; onto a
    /// picture line from beside it, the nearest picture is selected; any
    /// other landing on a picture line (a click beside the pictures, ↑, ↓)
    /// is the stop after them.
    static func snap(_ proposed: NSRange, previous: NSRange, in text: NSString) -> NSRange {
        guard text.length > 0, proposed.location <= text.length else { return proposed }
        if proposed.length > 0 { return widened(proposed, in: text) }
        let c = proposed.location
        if let line = pictureLine(at: c, in: text) {
            let start = line.content.location, end = NSMaxRange(line.content)
            if c == end { return proposed }
            let pictures = line.atoms
            if let i = pictures.firstIndex(where: { $0.range == previous }) {
                if c <= previous.location {
                    if i > 0 { return pictures[i - 1].range }
                    return start > 0 ? caret(start - 1) : previous
                }
                return i + 1 < pictures.count ? pictures[i + 1].range : caret(end)
            }
            if previous.length == 0, previous.location == end { return pictures[pictures.count - 1].range }
            if previous.length == 0, start > 0, previous.location == start - 1 { return pictures[0].range }
            return caret(end)
        }
        // A picture inside a line of words: the caret steps over it whole.
        let line = content(of: text.paragraphRange(for: NSRange(location: c, length: 0)), in: text)
        if let atom = atoms(in: text, range: line).first(where: { c > $0.range.location && c < NSMaxRange($0.range) }) {
            return atom.range
        }
        return proposed
    }

    /// A ranged selection grown to take every picture it cuts into whole.
    static func widened(_ range: NSRange, in text: NSString) -> NSRange {
        let lines = text.paragraphRange(for: range)
        var out = range
        for atom in atoms(in: text, range: content(of: lines, in: text)) {
            let cut = NSIntersectionRange(atom.range, out).length
            if cut > 0, cut < atom.range.length { out = NSUnionRange(out, atom.range) }
        }
        return out
    }

    /// What Backspace at `caret` selects instead of deleting a character: the
    /// picture right before the caret, or the last picture of the line above
    /// when the caret starts the line after a picture line. Nil: delete as usual.
    static func backspace(at caret: Int, in text: NSString) -> NSRange? {
        guard caret > 0, caret <= text.length else { return nil }
        let line = text.paragraphRange(for: NSRange(location: caret - 1, length: 0))
        let content = content(of: line, in: text)
        if caret == line.location + line.length, caret > NSMaxRange(content) {
            // The caret starts the next line: joining it would bury words in
            // pictures. An empty next line just goes.
            let next = Self.content(of: text.paragraphRange(for: NSRange(location: caret, length: 0)), in: text)
            guard caret < text.length, next.length > 0 else { return nil }
            return pictureLine(content, in: text)?.last?.range
        }
        return atoms(in: text, range: content).first { $0.range.location < caret && caret <= NSMaxRange($0.range) }?.range
    }

    /// What forward Delete at `caret` selects, as Backspace on the other side:
    /// the picture right after the caret, or the first one of the line under
    /// it, over the break between two blocks. Nil: delete as usual.
    static func forwardDelete(at caret: Int, in text: NSString) -> NSRange? {
        guard caret >= 0, caret < text.length else { return nil }
        let line = content(of: text.paragraphRange(for: NSRange(location: caret, length: 0)), in: text)
        if caret < NSMaxRange(line) { return atoms(in: text, range: line).first { $0.range.location <= caret && caret < NSMaxRange($0.range) }?.range }
        // An empty line just goes.
        guard line.length > 0, let next = BlockGaps.nextLine(under: line, in: text) else { return nil }
        return pictureLine(content(of: next, in: text), in: text)?.first?.range
    }

    /// Typing at the stop after a picture line starts a new line under it,
    /// so the words never land beside the pictures: what to put before them.
    static func typingPrefix(at caret: Int, in text: NSString) -> String? {
        guard let line = pictureLine(at: caret, in: text), caret == NSMaxRange(line.content) else { return nil }
        return "\n"
    }

    /// The picture a selection is, exactly.
    static func selected(_ selection: NSRange, in text: NSString) -> Atom? {
        guard selection.length > 0, NSMaxRange(selection) <= text.length else { return nil }
        let line = content(of: text.paragraphRange(for: selection), in: text)
        return atoms(in: text, range: line).first { $0.range == selection }
    }

    private static func caret(_ at: Int) -> NSRange { NSRange(location: at, length: 0) }
}
