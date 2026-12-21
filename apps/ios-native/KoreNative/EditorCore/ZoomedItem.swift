import Foundation

/// Writing inside a list item the editor is zoomed into, an open page above
/// all (Tauri's block-zoom-editing.ts): the item's line reads as the page's
/// title and everything written under it stays under it in the file. The
/// lines keep the whitespace that nests them (`hang`), which the page hides.
///
/// Foundation only, no view or layout calls: text in, ranges and edits out.
struct ZoomedItem: Equatable {
    /// What the page shows: the item and every line under it.
    let zoom: NSRange
    /// The item's own line, the page's title.
    let root: NSRange
    /// The whitespace the page's own lines start with in the file.
    let hang: String

    /// One replacement and where the caret stands after it.
    struct Edit: Equatable {
        let range: NSRange
        let replacement: String
        let caret: Int
    }

    /// Nil when `zoom` shows anything but a list item (a section, a paragraph).
    init?(_ zoom: NSRange?, in text: NSString) {
        guard let zoom, zoom.location < text.length, NSMaxRange(zoom) <= text.length else { return nil }
        let root = text.lineRange(for: NSRange(location: zoom.location, length: 0))
        let raw = text.substring(with: root)
        guard BlockModel.isItem(raw) else { return nil }
        self.zoom = zoom
        self.root = root
        let width = BlockModel.width(of: raw)
        var at = NSMaxRange(root)
        while at < NSMaxRange(zoom) {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(line)
            guard let indent = BlockModel.width(ofLine: line, in: text), indent > width else { continue }
            hang = Self.indent(of: text.substring(with: line))
            return
        }
        let indent = Self.indent(of: raw)
        hang = indent + (indent.hasSuffix("\t") ? "\t" : "  ")
    }

    private static func indent(of raw: String) -> String { String(raw.prefix { $0 == " " || $0 == "\t" }) }

    /// How many characters at the start of `line` only nest it under the
    /// page's title: out of sight, and never a place for the caret.
    func lead(of line: NSRange, in text: NSString) -> Int {
        guard line.location > root.location, line.location < NSMaxRange(zoom) || line.location == text.length else { return 0 }
        let room = BlockModel.width(hang[...])
        var width = 0
        var count = 0
        for character in Self.indent(of: text.substring(with: line)) {
            width += BlockModel.width(String(character)[...])
            guard width <= room else { break }
            count += 1
        }
        return count
    }

    /// The title's words: its marker and its `^id` are out of sight, and no
    /// place for the caret or for a delete.
    func title(in text: NSString) -> NSRange {
        let line = Line(root, in: text)
        return NSRange(location: line.words, length: line.tail - line.words)
    }

    /// Return in the title: what follows the caret becomes the page's first
    /// bullet. The title keeps its `^id`, so the page stays a page.
    func split(_ selection: NSRange, in text: NSString) -> Edit? {
        let content = ImageAtoms.content(of: root, in: text)
        guard selection.location >= root.location, NSMaxRange(selection) <= NSMaxRange(content) else { return nil }
        let line = Line(root, in: text)
        let from = min(max(selection.location, line.words), line.tail)
        let to = min(max(NSMaxRange(selection), from), line.tail)
        let words = text.substring(with: NSRange(location: to, length: line.tail - to))
        let kept = text.substring(with: NSRange(location: line.tail, length: NSMaxRange(content) - line.tail))
        let bullet = kept + "\n" + hang + "- "
        return Edit(range: NSRange(location: from, length: NSMaxRange(content) - from),
                    replacement: bullet + words.drop { $0 == " " },
                    caret: from + (bullet as NSString).length)
    }

    /// Typing or deleting over the whole item, its marker included: the item
    /// stays, `string` its title now (block-zoom-editing.ts deleteInZoom).
    /// Nil when `range` leaves the title's line, or some of what is under it.
    func replaced(_ range: NSRange, with string: String, in text: NSString) -> Edit? {
        let content = ImageAtoms.content(of: root, in: text)
        let end = NSMaxRange(ImageAtoms.content(of: zoom, in: text))
        let line = Line(root, in: text)
        guard range.location < line.words, NSMaxRange(range) >= end,
              end > NSMaxRange(content) || EmbedSyntax.pageId(text.substring(with: content)) != nil else { return nil }
        let words = string.trimmingCharacters(in: .newlines)
        let cut = words.firstIndex(of: "\n") ?? words.endIndex
        var id = text.substring(with: NSRange(location: line.tail, length: NSMaxRange(content) - line.tail)).trimmingCharacters(in: .whitespaces)
        if cut > words.startIndex, !id.isEmpty { id = " " + id }
        let one = cut == words.endIndex
        let typed = one ? words : String(words[..<cut]) + id + String(words[cut...])
        return Edit(range: NSRange(location: line.words, length: end - line.words),
                    replacement: one ? words + id : typed, caret: line.words + (typed as NSString).length)
    }

    /// Every edit, first to last, that puts what was written back under the
    /// page's title: a line at its margin (a paste, a block from the slash
    /// menu, a kind changed) takes the page's whitespace, and an id the title
    /// ran into takes its space back. Empty when all is in place.
    func strays(in text: NSString, fences: [NSRange]) -> [Edit] {
        var edits: [Edit] = []
        let title = text.substring(with: ImageAtoms.content(of: root, in: text)) as NSString
        let joined = title.range(of: #"(?<=[^ \t])\^page-[A-Za-z0-9-]+[ \t]*$"#, options: .regularExpression)
        if joined.location != NSNotFound {
            edits.append(Edit(range: NSRange(location: root.location + joined.location, length: 0), replacement: " ", caret: 0))
        }
        let width = BlockModel.width(of: title as String)
        var at = NSMaxRange(root)
        while at < NSMaxRange(zoom) {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            let fence = fences.first { $0.location == line.location }
            at = max(NSMaxRange(line), fence.map(NSMaxRange) ?? 0)
            guard let indent = BlockModel.width(ofLine: line, in: text), indent <= width else { continue }
            let raw = text.substring(with: line)
            // A code block moves whole, its own indents kept.
            var inside = line.location
            repeat {
                let next = text.lineRange(for: NSRange(location: inside, length: 0))
                let own = fence == nil ? (Self.indent(of: raw) as NSString).length : 0
                edits.append(Edit(range: NSRange(location: inside, length: own), replacement: hang, caret: 0))
                inside = NSMaxRange(next)
            } while fence != nil && inside < at
        }
        return edits
    }

    // MARK: Lines and their ids

    /// Several lines pasted into a line that ends in a hidden `^id`: the id
    /// stays on the first of them (it names that line, and makes a page one).
    /// Nil when the plain replacement is right.
    static func pasted(_ string: String, over selection: NSRange, in text: NSString) -> Edit? {
        guard let cut = string.firstIndex(of: "\n") else { return nil }
        let line = BlockModel.line(at: selection.location, in: text)
        let content = ImageAtoms.content(of: line, in: text)
        guard let tail = BlockIds.tail(of: text.substring(with: content)) else { return nil }
        let id = NSRange(location: content.location + tail.location, length: tail.length)
        guard NSMaxRange(selection) <= id.location else { return nil }
        let after = text.substring(with: NSRange(location: NSMaxRange(selection), length: id.location - NSMaxRange(selection)))
        let first = String(string[..<cut]), rest = String(string[cut...])
        let mark = text.substring(with: id)
        let head = first + (mark.hasPrefix("^") && !first.isEmpty ? " " : "") + mark + rest
        return Edit(range: NSRange(location: selection.location, length: NSMaxRange(content) - selection.location),
                    replacement: head + after, caret: selection.location + (head as NSString).length)
    }

    /// Where the words of a line start (past its marker) and end (before its
    /// hidden `^id`).
    private struct Line {
        let words: Int
        let tail: Int
        init(_ line: NSRange, in text: NSString) {
            let content = ImageAtoms.content(of: line, in: text)
            let raw = text.substring(with: content)
            let marker = raw.range(of: BlockModel.listPattern, options: .regularExpression).map { (raw[$0] as NSString).length } ?? 0
            words = content.location + marker
            tail = max(words, content.location + (BlockIds.hiddenTail(raw)?.start ?? content.length))
        }
    }

    /// Backspace at the start of `line`'s words, or Delete at the end of the
    /// line above: the two become one line, without `line`'s list marker.
    /// `lead` is the whitespace `line` hides. The upper line's `^id` stays at
    /// its end (a page stays a page). In `code` a marker or an id is code: only
    /// the hidden whitespace goes. Nil when nothing is hidden there, so the
    /// key's own delete is right.
    static func joined(_ line: NSRange, lead: Int, code: Bool, in text: NSString) -> Edit? {
        guard line.location > 0 else { return nil }
        let above = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
        let raw = text.substring(with: above)
        let start = code ? line.location + lead : max(line.location + lead, Line(line, in: text).words)
        if BlockModel.isBlank(raw) {
            return lead > 0 ? Edit(range: above, replacement: "", caret: start - above.length) : nil
        }
        let upper = ImageAtoms.content(of: above, in: text)
        let hidden = !code && BlockIds.hiddenTail(text.substring(with: upper)).map { !$0.idOnly || BlockModel.isItem(raw) } == true
        guard hidden else {
            return start > line.location ? Edit(range: NSRange(location: NSMaxRange(upper), length: start - NSMaxRange(upper)), replacement: "", caret: NSMaxRange(upper)) : nil
        }
        let at = Line(above, in: text).tail
        let content = ImageAtoms.content(of: line, in: text)
        // One line, one id: the upper line's.
        let end = min(content.location + (BlockIds.hiddenTail(text.substring(with: content))?.start ?? content.length), NSMaxRange(content))
        let words = text.substring(with: NSRange(location: start, length: max(0, end - start)))
        var id = text.substring(with: NSRange(location: at, length: NSMaxRange(upper) - at))
        if !words.isEmpty, id.hasPrefix("^") { id = " " + id }
        return Edit(range: NSRange(location: at, length: NSMaxRange(content) - at), replacement: words + id, caret: at)
    }
}
