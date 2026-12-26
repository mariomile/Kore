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

        /// Where `selection` stands once the edit is in: one after it keeps its
        /// place, one that holds it grows or shrinks with it.
        func moved(_ selection: NSRange) -> NSRange {
            let grown = (text as NSString).length - range.length
            if selection.location >= NSMaxRange(range) { return NSRange(location: selection.location + grown, length: selection.length) }
            guard selection.location <= range.location, NSMaxRange(selection) >= NSMaxRange(range) else { return selection }
            return NSRange(location: selection.location, length: selection.length + grown)
        }
    }

    /// The post a caret at `offset` would stand in, its two ends included.
    /// Questions about one key share `walks`, so a long nested list is climbed once.
    static func at(_ offset: Int, in text: NSString, walks: LazyWalks? = nil) -> Post? {
        guard let post = card(at: offset, in: text, walks: walks), post.holds(offset) else { return nil }
        return post
    }

    /// The post whose card draws the line at `offset`: its own lines and the
    /// person's words under it.
    static func card(at offset: Int, in text: NSString, walks: LazyWalks? = nil) -> Post? {
        guard offset >= 0, offset <= text.length, text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
        guard let card = EditorSyntax.xCard(text, line, walks: walks) else { return nil }
        return Post(item: card.item, range: card.post)
    }

    /// The upper of two posts in a row with no empty line between them, which a
    /// touch in the room between asks for.
    static func gap(from above: Post?, to under: Post?) -> Post? {
        guard let above, let under, above != under, under.range.location - NSMaxRange(above.item) <= 1 else { return nil }
        return above
    }

    /// The post the note ends with.
    static func last(in text: NSString) -> Post? {
        let ends = text.length > 0 && text.character(at: text.length - 1) == 10
        return at(ends ? text.length - 1 : text.length, in: text)
    }

    /// The post `selection` is, exactly.
    static func selected(_ selection: NSRange, in text: NSString, walks: LazyWalks? = nil) -> Post? {
        guard selection.length > 0, let post = at(selection.location, in: text, walks: walks), post.range == selection else { return nil }
        return post
    }

    // MARK: The caret

    /// Where a selection may land: `proposed`, moved out of any post. An arrow
    /// goes on the way it was going, past every post in a row; with no line on
    /// that side the post is selected. A longer selection takes a post whole,
    /// or leaves it whole when its moving edge comes back. `zoom` is the part
    /// of the note shown: the caret never goes out of it.
    static func snap(_ proposed: NSRange, previous: NSRange, in text: NSString, zoom: NSRange? = nil) -> NSRange {
        guard proposed.location >= 0, NSMaxRange(proposed) <= text.length else { return proposed }
        let walks = LazyWalks()
        if proposed.length > 0 { return whole(proposed, previous: previous, in: text, walks) }
        guard let post = at(proposed.location, in: text, walks: walks) else { return proposed }
        let up: Bool
        if previous == post.range {
            // From the selected post: an edge or a line beyond it.
            guard proposed.location == post.range.location || proposed.location == NSMaxRange(post.range) else { return previous }
            up = proposed.location == post.range.location
        } else {
            up = previous.location > NSMaxRange(post.range)
        }
        guard let stop = up ? stop(above: post, in: text) : stop(under: post, in: text) else { return post.range }
        if let zoom, stop < zoom.location || stop >= NSMaxRange(zoom) && NSMaxRange(zoom) < text.length { return post.range }
        return NSRange(location: stop, length: 0)
    }

    /// The end of the first line above `post` that is no post's.
    private static func stop(above post: Post, in text: NSString) -> Int? {
        var offset = post.range.location - 1
        while offset >= 0, let next = at(offset, in: text) { offset = next.range.location - 1 }
        guard offset >= 0 else { return nil }
        // Above the note's first block there are only its properties.
        if let properties = BlockModel.frontmatter(text), offset < NSMaxRange(properties) { return nil }
        return offset
    }

    /// The start of the first line under `post` that is no post's.
    private static func stop(under post: Post, in text: NSString) -> Int? {
        var offset = NSMaxRange(post.range) + 1
        while offset <= text.length, let next = at(offset, in: text) { offset = NSMaxRange(next.range) + 1 }
        return offset <= text.length ? offset : nil
    }

    private static func whole(_ proposed: NSRange, previous: NSRange, in text: NSString, _ walks: LazyWalks) -> NSRange {
        var start = proposed.location, end = NSMaxRange(proposed)
        if let post = at(start, in: text, walks: walks), start > post.range.location, start < NSMaxRange(post.range) {
            let back = NSMaxRange(previous) == end && previous.location < start
            start = back ? NSMaxRange(post.range) : post.range.location
        }
        if let post = at(end, in: text, walks: walks), end > post.range.location, end < NSMaxRange(post.range) {
            let back = previous.location == proposed.location && NSMaxRange(previous) > end
            end = back ? post.range.location : NSMaxRange(post.range)
        }
        return start < end ? NSRange(location: start, length: end - start) : previous
    }

    // MARK: Backspace, Delete, and typing on a selected post

    /// What a key, a paste or a deletion that meets a post does instead.
    enum Change: Equatable {
        /// The edit, the caret where it says.
        case edit(Edit)
        /// The post selected, once `removing` (an empty line under it) is gone.
        case select(NSRange, removing: NSRange?)
    }

    /// What writing `typed` over `range` does when it meets a post; nil when
    /// it meets none. `caret` is the selection as it stands: a deletion of
    /// one character beside it is Backspace or forward Delete. `opened` is the
    /// line it stands on, when it was made under a post.
    static func change(_ range: NSRange, typing typed: String, caret: NSRange, opened: Opened? = nil, in text: NSString) -> Change? {
        let walks = LazyWalks()
        if let post = selected(range, in: text, walks: walks) {
            return .edit(typed.isEmpty ? deletion(of: post, in: text) : writing(typed, under: post, in: text))
        }
        guard range.length > 0 else {
            guard !typed.isEmpty else { return nil }
            if let post = at(range.location, in: text, walks: walks) { return .edit(writing(typed, under: post, in: text)) }
            guard !typed.hasPrefix("\n"), isRightUnder(range.location, in: text, walks) else { return nil }
            // Markdown would read the words as the post's last line going on, and
            // a line under them as more of the words.
            let under = BlockGaps.room(under: text.lineRange(for: range), for: typed, in: text)
            return .edit(Edit(range: range, text: "\n" + typed + under, caret: range.location + 1 + (typed as NSString).length))
        }
        if typed.isEmpty, range.length == 1, caret.length == 0 {
            if caret.location == range.location { return forwardDelete(at: range.location, in: text, walks: walks) }
            if caret.location == NSMaxRange(range) { return backspace(at: caret.location, opened: opened, in: text, walks: walks) }
        }
        // A word or a line deleted into a post selects it instead; words
        // written over a part of it go under it.
        if let post = cut(by: range, in: text, walks) {
            return typed.isEmpty ? .select(post.range, removing: nil) : .edit(writing(typed, under: post, in: text))
        }
        let spared = sparing(range, writing: typed, in: text, walks)
        guard spared != range else { return nil }
        if !typed.trimmingCharacters(in: .newlines).isEmpty, let lines = WholeLines(spared, in: text) { return .edit(lines.writing(typed)) }
        return .edit(Edit(range: spared, text: typed, caret: spared.location + (typed as NSString).length))
    }

    /// `typed` on a line of its own under `post`; Return alone only makes the line.
    static func writing(_ typed: String, under post: Post, in text: NSString) -> Edit {
        let line = lineUnder(post, in: text), words = (typed == "\n" ? "" : typed) as NSString
        let place = NSRange(location: line.caret - line.range.location, length: 0)
        return Edit(range: line.range, text: (line.text as NSString).replacingCharacters(in: place, with: words as String), caret: line.caret + words.length)
    }

    /// Whether `offset` starts an empty line with a post right above it.
    private static func isRightUnder(_ offset: Int, in text: NSString, _ walks: LazyWalks?) -> Bool {
        guard offset > 0, at(offset - 1, in: text, walks: walks).map({ NSMaxRange($0.range) + 1 == offset }) == true else { return false }
        return BlockGaps.isBlank(text, text.lineRange(for: NSRange(location: offset, length: 0)))
    }

    /// A line made under a post for words, and the room the post had under it
    /// before: Backspace on the line, empty again, puts that room back.
    struct Opened: Equatable {
        /// Where the line starts.
        let line: Int
        /// The length of the newlines from the post to the next block.
        let room: Int

        /// The line `edit` makes under `post` in `text`, which has yet to take it.
        init(_ edit: Edit, under post: Post, in text: NSString) {
            let made = edit.text as NSString
            let upToCaret = NSRange(location: 0, length: edit.caret - edit.range.location)
            let newline = made.rangeOfCharacter(from: .newlines, options: .backwards, range: upToCaret)
            line = newline.location == NSNotFound ? edit.range.location : edit.range.location + NSMaxRange(newline)
            room = PostBlock.room(under: post, in: text).length
        }
    }

    /// The post's last newline and the empty lines under it.
    private static func room(under post: Post, in text: NSString) -> NSRange {
        let start = NSMaxRange(post.range)
        var end = min(start + 1, text.length)
        while end < text.length {
            let line = text.lineRange(for: NSRange(location: end, length: 0))
            guard BlockGaps.isBlank(text, line) else { break }
            end = NSMaxRange(line)
        }
        return NSRange(location: start, length: end - start)
    }

    /// Backspace at the start of the line under a post selects it. An empty
    /// line goes first, and nothing else: the block break over it stays, and so
    /// does the note's last newline. A line `opened` under the post goes with
    /// all that came with it. Nil elsewhere.
    static func backspace(at caret: Int, opened: Opened? = nil, in text: NSString, walks: LazyWalks? = nil) -> Change? {
        guard caret > 0 else { return nil }
        // Over the block break, when there is one.
        let start = isRightUnder(caret - 1, in: text, walks) ? caret - 1 : caret
        guard let post = at(start - 1, in: text, walks: walks), start == NSMaxRange(post.range) + 1 else { return nil }
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        guard BlockGaps.isBlank(text, line) else {
            // Words of their own right under the break; a block of its own joins up as anywhere.
            return start == caret || runsOn(line, in: text) ? .select(post.range, removing: nil) : nil
        }
        if let opened, opened.line == line.location {
            let room = room(under: post, in: text), added = room.length - opened.room
            // Past the post's own newline: an edit that touches the post draws its card again.
            return .select(post.range, removing: added > 0 ? NSRange(location: room.location + min(opened.room, 1), length: added) : nil)
        }
        let next = NSMaxRange(line)
        if start < caret { return .select(post.range, removing: next < text.length ? line : NSRange(location: caret - 1, length: 1)) }
        // The break itself: it stays before words Markdown would read as the
        // post's last line going on.
        guard next > caret, next == text.length || !runsOn(text.lineRange(for: NSRange(location: next, length: 0)), in: text) else {
            return .select(post.range, removing: nil)
        }
        return .select(post.range, removing: line)
    }

    /// Whether the words of `line`, right under a quote, read as more of it.
    private static func runsOn(_ line: NSRange, in text: NSString) -> Bool {
        let words = text.substring(with: line)
        return !BlockModel.isBlank(words) && words.range(of: BlockOps.startsBlock, options: .regularExpression) == nil
    }

    /// The post a forward Delete selects from the end of the line above it.
    static func forwardDelete(at caret: Int, in text: NSString, walks: LazyWalks? = nil) -> Change? {
        guard caret + 1 < text.length, text.character(at: caret) == 10, at(caret, in: text, walks: walks) == nil,
              let post = at(caret + 1, in: text, walks: walks), post.range.location == caret + 1 else { return nil }
        return .select(post.range, removing: nil)
    }

    /// The post an edit over `range` would cut into.
    private static func cut(by range: NSRange, in text: NSString, _ walks: LazyWalks) -> Post? {
        [range.location, NSMaxRange(range)].lazy.compactMap { at($0, in: text, walks: walks) }.first { post in
            let shared = NSIntersectionRange(post.range, range).length
            return shared > 0 && shared < post.range.length
        }
    }

    /// `range` without a line break a post beside it needs: words joined to
    /// its byline or to the end of its quote would break its Markdown.
    private static func sparing(_ range: NSRange, writing typed: String, in text: NSString, _ walks: LazyWalks) -> NSRange {
        var start = range.location, end = NSMaxRange(range)
        if let above = at(start, in: text, walks: walks), start == NSMaxRange(above.range) { start += 1 }
        if end > start, let under = at(end, in: text, walks: walks), end == under.range.location, !typed.hasSuffix("\n") {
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

    /// The deletions of the posts at `starts` that leave words of the person's.
    static func deletions(at starts: [Int], in text: NSString) -> [Edit] {
        starts.compactMap { at($0, in: text) }.map { deletion(of: $0, in: text) }.filter { !$0.text.isEmpty }
    }

    /// The edits that take `blocks` out together, in order, with no empty line
    /// left (`BlockOps.removals`). The person's words under a post among them
    /// stay, as Backspace on it leaves them.
    static func removals(of blocks: [NSRange], in text: NSString) -> [BlockOps.Edit] {
        let posts = deletions(at: blocks.map(\.location), in: text)
        let others = blocks.filter { block in !posts.contains { $0.range.location == block.location } }
        return BlockOps.joined(posts.map(\.range) + BlockOps.removals(of: others, in: text)).map { span in
            (span, posts.filter { NSLocationInRange($0.range.location, span) }.map(\.text).joined())
        }
    }

    /// An empty line under the post (and the words under it in its item), the
    /// caret on it: the block break and one line, as `BlockGaps` reads blank
    /// lines, reusing those already there. Under a parent item, the next item.
    /// It goes in after the post's last newline, never before it: an edit that
    /// touches the post has its whole card styled and drawn again.
    static func lineUnder(_ post: Post, in text: NSString) -> Edit {
        let itemEnd = NSMaxRange(post.item)
        let ends = text.character(at: itemEnd - 1) == 10
        let insert = { (string: String) in
            let start = ends ? string : "\n" + string
            return Edit(range: NSRange(location: itemEnd, length: 0), text: ends ? string + "\n" : start, caret: itemEnd + (start as NSString).length)
        }
        let depth = indent(of: post, in: text)
        guard depth.isEmpty else { return insert(depth + "- ") }
        guard ends else { return insert("\n") }
        // Only an empty last line under it: that one is the break.
        guard itemEnd < text.length else { return Edit(range: NSRange(location: itemEnd, length: 0), text: "\n", caret: itemEnd + 1) }
        let first = text.lineRange(for: NSRange(location: itemEnd, length: 0))
        guard BlockGaps.isBlank(text, first), NSMaxRange(first) > first.location, text.character(at: NSMaxRange(first) - 1) == 10 else { return insert("\n") }
        let second = text.lineRange(for: NSRange(location: NSMaxRange(first), length: 0))
        guard second.length == 0 || BlockGaps.isBlank(text, second) else { return insert("\n") }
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
        let byline = text.substring(with: line) as NSString
        guard let match = EditorSyntax.xByline.firstMatch(in: byline as String, range: NSRange(location: 0, length: byline.length)) else { return nil }
        return byline.substring(with: match.range(at: 1))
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

    /// What the post says, for Copy text.
    static func plainText(of post: Post, in text: NSString) -> String {
        words(of: post, in: text).map(\.text).joined(separator: "\n\n")
    }

    /// The edit that writes `texts` over the words `opened` from the post at
    /// `start`. Nil when nothing changes, or when that post no longer says
    /// what was opened: the note moved under the fields.
    static func rewording(postAt start: Int, opened: [Words], as texts: [String], in text: NSString) -> Edit? {
        guard let post = at(start, in: text) else { return nil }
        let now = words(of: post, in: text)
        return now.map(\.text) == opened.map(\.text) ? rewording(now, as: texts, in: text) : nil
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
