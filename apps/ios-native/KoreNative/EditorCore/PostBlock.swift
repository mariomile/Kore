import Foundation

/// A post saved from X as a closed block (Mario 2026-12-22): the caret never
/// stops in it and its Markdown never shows. Arrows pass over it, Backspace
/// under it selects it and then deletes it, and what is typed on a selected
/// post goes on a line under it. The person's own words under the post, in
/// the same list item, stay ordinary text.
///
/// Pure rules over the text and the selection, which both editors call
/// (`ImageAtoms` is the same for pictures). Foundation only.
enum PostBlock {
    struct Post: Equatable {
        /// The list item, the person's own words under the post included.
        let item: NSRange
        /// The closed part: the byline to the end of the quote, without the
        /// last newline. A selection of exactly this is the post selected.
        let range: NSRange

        func holds(_ offset: Int) -> Bool { offset >= range.location && offset <= NSMaxRange(range) }
    }

    /// An edit and where the caret stands after it.
    struct Edit: Equatable {
        let range: NSRange
        let text: String
        let caret: Int
    }

    /// The post a caret at `offset` would stand in, its two ends included.
    static func at(_ offset: Int, in text: NSString) -> Post? {
        guard offset >= 0, offset <= text.length, text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
        guard let card = EditorSyntax.xCard(text, line) else { return nil }
        let post = Post(item: card.item, range: card.post)
        return post.holds(offset) ? post : nil
    }

    /// The post `selection` is, exactly.
    static func selected(_ selection: NSRange, in text: NSString) -> Post? {
        guard selection.length > 0, let post = at(selection.location, in: text), post.range == selection else { return nil }
        return post
    }

    // MARK: The caret

    /// Where a selection may land: `proposed`, moved out of any post. An arrow
    /// goes on the way it was going, past every post in a row; with no line on
    /// that side the post is selected. A longer selection takes a post whole,
    /// or leaves it whole when its moving edge comes back.
    static func snap(_ proposed: NSRange, previous: NSRange, in text: NSString) -> NSRange {
        guard proposed.location >= 0, NSMaxRange(proposed) <= text.length else { return proposed }
        if proposed.length > 0 { return whole(proposed, previous: previous, in: text) }
        guard let post = at(proposed.location, in: text) else { return proposed }
        let up: Bool
        if previous == post.range {
            // From the selected post: an edge or a line beyond it.
            guard proposed.location == post.range.location || proposed.location == NSMaxRange(post.range) else { return previous }
            up = proposed.location == post.range.location
        } else {
            up = previous.location > NSMaxRange(post.range)
        }
        return (up ? stop(above: post, in: text) : stop(under: post, in: text)).map { NSRange(location: $0, length: 0) } ?? post.range
    }

    /// The end of the first line above `post` that is no post's.
    private static func stop(above post: Post, in text: NSString) -> Int? {
        var offset = post.range.location - 1
        while offset >= 0, let next = at(offset, in: text) { offset = next.range.location - 1 }
        guard offset >= 0 else { return nil }
        // Above the note's first block there are only its properties.
        if let properties = BlockModel.protectedRanges(text).frontmatter, offset < NSMaxRange(properties) { return nil }
        return offset
    }

    /// The start of the first line under `post` that is no post's.
    private static func stop(under post: Post, in text: NSString) -> Int? {
        var offset = NSMaxRange(post.range) + 1
        while offset <= text.length, let next = at(offset, in: text) { offset = NSMaxRange(next.range) + 1 }
        return offset <= text.length ? offset : nil
    }

    private static func whole(_ proposed: NSRange, previous: NSRange, in text: NSString) -> NSRange {
        var start = proposed.location, end = NSMaxRange(proposed)
        if let post = at(start, in: text), start > post.range.location, start < NSMaxRange(post.range) {
            let back = NSMaxRange(previous) == end && previous.location < start
            start = back ? NSMaxRange(post.range) : post.range.location
        }
        if let post = at(end, in: text), end > post.range.location, end < NSMaxRange(post.range) {
            let back = previous.location == proposed.location && NSMaxRange(previous) > end
            end = back ? post.range.location : NSMaxRange(post.range)
        }
        return start < end ? NSRange(location: start, length: end - start) : previous
    }

    // MARK: Backspace, Delete, and typing on a selected post

    /// What Backspace right under a post does: selects it, its empty line
    /// (`remove`) gone first.
    struct Backspace: Equatable {
        let remove: NSRange?
        let select: NSRange
    }

    /// Backspace at the start of the line right under a post; nil elsewhere.
    static func backspace(at caret: Int, in text: NSString) -> Backspace? {
        guard caret > 0, let post = at(caret - 1, in: text), caret == NSMaxRange(post.range) + 1 else { return nil }
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        guard BlockGaps.isBlank(text, line) else { return Backspace(remove: nil, select: post.range) }
        // The line's own break stays before words Markdown would otherwise
        // read as the post's last line going on.
        let next = NSMaxRange(line)
        if next > caret, next < text.length {
            let words = text.substring(with: text.lineRange(for: NSRange(location: next, length: 0)))
            if !BlockModel.isBlank(words), words.range(of: BlockOps.startsBlock, options: .regularExpression) == nil {
                return Backspace(remove: nil, select: post.range)
            }
        }
        return Backspace(remove: NSRange(location: caret - 1, length: 1), select: post.range)
    }

    /// The post a forward Delete selects from the end of the line above it.
    static func forwardDelete(at caret: Int, in text: NSString) -> NSRange? {
        guard caret + 1 < text.length, text.character(at: caret) == 10, at(caret, in: text) == nil,
              let post = at(caret + 1, in: text), post.range.location == caret + 1 else { return nil }
        return post.range
    }

    /// The post a deletion of `range` would cut into.
    static func cut(by range: NSRange, in text: NSString) -> Post? {
        [range.location, NSMaxRange(range)].lazy.compactMap { at($0, in: text) }.first { post in
            let shared = NSIntersectionRange(post.range, range).length
            return shared > 0 && shared < post.range.length
        }
    }

    /// `range` without a line break a post beside it needs: words joined to
    /// its byline or to the end of its quote would break its Markdown.
    static func sparing(_ range: NSRange, writing typed: String, in text: NSString) -> NSRange {
        var start = range.location, end = NSMaxRange(range)
        if let above = at(start, in: text), start == NSMaxRange(above.range) { start += 1 }
        if end > start, let under = at(end, in: text), end == under.range.location, !typed.hasSuffix("\n") {
            let startsLine = start == 0 || text.character(at: start - 1) == 10
            if !startsLine || !typed.isEmpty { end -= 1 }
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    /// The post gone, with its line; the person's own words under it stay,
    /// where the post stood.
    static func deletion(of post: Post, in text: NSString) -> Edit {
        let newline = NSMaxRange(post.item) > post.item.location && text.character(at: NSMaxRange(post.item) - 1) == 10
        let rest = NSRange(location: NSMaxRange(post.range), length: NSMaxRange(post.item) - NSMaxRange(post.range))
        var lines = text.substring(with: rest).components(separatedBy: "\n")
        if newline { lines.removeLast() }
        lines = Array(lines.drop(while: BlockModel.isBlank))
        guard let first = lines.first else { return Edit(range: post.item, text: "", caret: post.item.location) }
        // Out to the depth the post stood at.
        let depth = indent(of: post, in: text)
        let lead = first.prefix { $0 == " " || $0 == "\t" }.count
        let kept = lines.map { line in
            BlockModel.isBlank(line) ? "" : depth + line.dropFirst(min(lead, line.prefix { $0 == " " || $0 == "\t" }.count))
        }.joined(separator: "\n")
        return Edit(range: post.item, text: kept + (newline ? "\n" : ""), caret: post.item.location)
    }

    /// An empty line under the post (and the words under it in its item), the
    /// caret on it: the block break and one line, as `BlockGaps` reads blank
    /// lines, reusing those already there. Under a parent item, the next item.
    static func lineUnder(_ post: Post, in text: NSString) -> Edit {
        let itemEnd = NSMaxRange(post.item)
        let ends = text.character(at: itemEnd - 1) == 10
        let end = ends ? itemEnd - 1 : itemEnd
        let insert = { (string: String) in
            Edit(range: NSRange(location: end, length: 0), text: string, caret: end + (string as NSString).length)
        }
        let depth = indent(of: post, in: text)
        guard depth.isEmpty else { return insert("\n" + depth + "- ") }
        guard ends else { return insert("\n\n") }
        // Only an empty last line under it: that one is the break.
        guard itemEnd < text.length else { return Edit(range: NSRange(location: itemEnd, length: 0), text: "\n", caret: itemEnd + 1) }
        let first = text.lineRange(for: NSRange(location: itemEnd, length: 0))
        guard BlockGaps.isBlank(text, first), NSMaxRange(first) > first.location, text.character(at: NSMaxRange(first) - 1) == 10 else { return insert("\n\n") }
        let second = text.lineRange(for: NSRange(location: NSMaxRange(first), length: 0))
        guard second.length == 0 || BlockGaps.isBlank(text, second) else { return insert("\n\n") }
        return Edit(range: NSRange(location: second.location, length: 0), text: "", caret: second.location)
    }

    private static func indent(of post: Post, in text: NSString) -> String {
        let byline = text.substring(with: text.lineRange(for: NSRange(location: post.range.location, length: 0)))
        return String(byline.prefix { $0 == " " || $0 == "\t" })
    }

    // MARK: Its address and its words

    /// The post's own page on X, as its byline links it.
    static func address(of post: Post, in text: NSString) -> String? {
        let line = text.lineRange(for: NSRange(location: post.range.location, length: 0))
        guard let match = EditorSyntax.xByline.firstMatch(in: text as String, range: line) else { return nil }
        return text.substring(with: match.range(at: 1))
    }

    /// A run of the post's words: its quoted lines up to a picture.
    struct Words: Equatable {
        /// From the first line's quote mark to the end of the last line.
        let range: NSRange
        /// What stands before each line's words (`  > `).
        let prefix: String
        /// The words as written, without the quote marks.
        let text: String
    }

    /// The post's words, run by run, its byline and pictures aside.
    static func words(of post: Post, in text: NSString) -> [Words] {
        var runs: [Words] = [], lines: [(range: NSRange, words: String)] = [], prefix = ""
        func close() {
            while lines.last?.words.isEmpty == true { lines.removeLast() }
            if let first = lines.first, let last = lines.last {
                runs.append(Words(range: NSUnionRange(first.range, last.range), prefix: prefix, text: lines.map { $0.words }.joined(separator: "\n")))
            }
            lines = []
        }
        var cursor = NSMaxRange(text.lineRange(for: NSRange(location: post.range.location, length: 0)))
        while cursor < NSMaxRange(post.range) {
            let line = text.lineRange(for: NSRange(location: cursor, length: 0))
            cursor = NSMaxRange(line)
            let content = ImageAtoms.content(of: line, in: text)
            let raw = text.substring(with: content)
            guard let mark = raw.range(of: #"^[ \t]+> ?"#, options: .regularExpression) else { continue }
            let words = String(raw[mark.upperBound...]).trimmingCharacters(in: .whitespaces)
            if prefix.isEmpty { prefix = String(raw[mark]).trimmingCharacters(in: .newlines).replacingOccurrences(of: #"> ?$"#, with: "> ", options: .regularExpression) }
            if !words.isEmpty, ImageAtoms.pictureLine(NSRange(location: 0, length: (words as NSString).length), in: words as NSString) != nil {
                close()
            } else if !words.isEmpty || !lines.isEmpty {
                lines.append((content, words))
            }
        }
        close()
        return runs
    }

    /// `runs` written anew as `texts`, one edit for all of them. A run left
    /// empty keeps its words; nil when nothing changes.
    static func rewording(_ runs: [Words], as texts: [String], in text: NSString) -> Edit? {
        guard let first = runs.first, let last = runs.last, runs.count == texts.count else { return nil }
        var out = "", at = first.range.location, changed = false
        for (run, typed) in zip(runs, texts) {
            let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            out += text.substring(with: NSRange(location: at, length: run.range.location - at))
            at = NSMaxRange(run.range)
            guard !words.isEmpty, words != run.text else { out += text.substring(with: run.range); continue }
            changed = true
            out += words.components(separatedBy: .newlines).map { line in
                let line = line.trimmingCharacters(in: .whitespaces)
                return line.isEmpty ? String(run.prefix.dropLast()) : run.prefix + line
            }.joined(separator: "\n")
        }
        guard changed else { return nil }
        let range = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        return Edit(range: range, text: out, caret: first.range.location)
    }
}
