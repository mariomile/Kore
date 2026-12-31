import Foundation

/// Where a caret may stand in a note. Each line is words, which take it, part
/// of a thing taken whole (a divider, a picture, a card), or out of sight (the
/// break between two blocks, a table's row of dashes, the line that closes a
/// code block, what a fold hides). An arrow or a press that comes down on one
/// that takes no caret goes on from there: this is the one place that says where.
///
/// Pure rules over the text; the editor says what it draws as a thing.
struct CaretMap {
    /// Where a caret goes on to: a line of words, without its newline, or a
    /// thing, to select.
    struct Stop: Equatable {
        let range: NSRange
        let isThing: Bool
    }

    enum Line: Equatable {
        case words, unseen
        /// Part of a thing, or of several one under the other, as two pictures
        /// on a line: each is selected on its own.
        case things([NSRange])
        /// Part of a closed block, a post: it is passed over, and selected
        /// only where nothing lies past it.
        case closed(NSRange)
    }

    let text: NSString
    /// The code blocks, in order.
    let fences: [NSRange]
    /// What the page shows: past the properties, or the block open full size.
    let shown: NSRange
    /// The line that closes a code block never shows.
    var hidesFences = true
    /// A table's row of dashes never does, on the caret's line too.
    var hidesDashes = true
    /// The thing or the closed block that a line is part of.
    var thing: (_ line: NSRange) -> Line? = { _ in nil }
    /// The folded lines around a place, the title over them left out.
    var fold: (_ place: Int) -> NSRange? = { _ in nil }

    func line(at place: Int) -> Line {
        let line = whole(at: place)
        guard line.length > 0 else { return .words }
        if fold(line.location) != nil { return .unseen }
        if let thing = thing(line) { return thing }
        if fences.contains(where: { NSLocationInRange(line.location, $0) }) { return closesCode(line) ? .unseen : .words }
        if BlockGaps.isBlank(text, line) { return BlockGaps.isBreak(line, in: text) && !isBetweenClosed(line) ? .unseen : .words }
        return hidesDashes && EditorSyntax.table(text, line)?.row == 1 ? .unseen : .words
    }

    /// The line at `place` when it closes a code block, out of sight.
    func closingLine(at place: Int) -> NSRange? {
        let line = whole(at: place)
        return line.length > 0 && closesCode(line) ? line : nil
    }

    /// The next stop after `range` that way, or the one before it; nil at the
    /// end of what is shown. Past a code block that ends the note there is its
    /// end, where a letter starts a line under it.
    func stop(beyond range: NSRange, forward: Bool) -> Stop? {
        var at = range, closed: Stop?
        while true {
            let whole = text.lineRange(for: at)
            // The empty line after a note's last newline is a place too.
            guard forward ? NSMaxRange(whole) < text.length || endsWithNewline(whole) && whole.length > 0 : whole.location > 0 else { return closed ?? (forward ? end(of: whole) : nil) }
            at = text.lineRange(for: NSRange(location: forward ? NSMaxRange(whole) : whole.location - 1, length: 0))
            guard forward ? at.location < NSMaxRange(shown) || NSMaxRange(shown) == text.length : at.location >= shown.location else { return closed }
            switch line(at: at.location) {
            case .words: return Stop(range: words(of: at), isThing: false)
            case .things(let things): return (forward ? things.first : things.last).map { Stop(range: $0, isThing: true) }
            case .closed(let block):
                closed = closed ?? Stop(range: block, isThing: true)
                at = block
            case .unseen: if let fold = fold(at.location) { at = NSUnionRange(at, fold) }
            }
        }
    }

    /// Where a caret that an arrow put at `place` goes on to, coming from
    /// `selection`; nil when it stands well there. With nowhere to go on it
    /// turns back.
    func stop(at place: Int, from selection: NSRange, forward: Bool) -> Stop? {
        if selection.length > 0 {
            switch line(at: selection.location) {
            case .things(let things):
                guard let at = things.firstIndex(of: selection) else { break }
                let next = at + (forward ? 1 : -1)
                if things.indices.contains(next) { return Stop(range: things[next], isThing: true) }
                return stop(beyond: selection, forward: forward) ?? Stop(range: selection, isThing: true)
            case .closed(selection): return stop(beyond: selection, forward: forward) ?? Stop(range: selection, isThing: true)
            default: break
            }
        }
        let line = whole(at: place), found = self.line(at: place)
        // A thing just past the block open full size is not the caret's to take.
        if found != .words, NSMaxRange(shown) < text.length, line.location >= NSMaxRange(shown) { return stop(beyond: line, forward: false) }
        switch found {
        case .words: return nil
        case .things(let things): return (forward ? things.first : things.last).map { Stop(range: $0, isThing: true) }
        case .closed(let block): return stop(beyond: block, forward: forward) ?? Stop(range: block, isThing: true)
        case .unseen:
            let from = fold(line.location).map { NSUnionRange(line, $0) } ?? line
            return stop(beyond: from, forward: forward) ?? stop(beyond: from, forward: !forward)
        }
    }

    /// Where a press that put the caret at `place` leaves it; nil when it
    /// stands well there. Off a line out of sight it goes back to the words
    /// above, but not past a post; a post it is on is the block pressed.
    func stop(pressedAt place: Int) -> Stop? {
        let line = whole(at: place)
        if case .closed(let block) = self.line(at: place) { return Stop(range: block, isThing: true) }
        guard self.line(at: place) == .unseen, fold(line.location) == nil else { return stop(at: place, from: NSRange(), forward: false) }
        if let end = end(of: line), stop(beyond: line, forward: true) == end { return end }
        if line.location > shown.location, case .closed = self.line(at: line.location - 1) { return stop(at: place, from: NSRange(), forward: true) }
        return stop(at: place, from: NSRange(), forward: false)
    }

    /// The end of `line` when it closes the code block that ends the note.
    private func end(of line: NSRange) -> Stop? {
        closesCode(line) && fold(line.location) == nil ? Stop(range: NSRange(location: NSMaxRange(words(of: line)), length: 0), isThing: false) : nil
    }

    private func closesCode(_ line: NSRange) -> Bool {
        hidesFences && fences.contains {
            NSLocationInRange(line.location, $0) && $0.location != line.location && NSMaxRange($0) == NSMaxRange(line) && BlockModel.isClosed($0, in: text)
        }
    }

    /// Between two posts there is no other place to write.
    private func isBetweenClosed(_ line: NSRange) -> Bool {
        guard line.location > 0, NSMaxRange(line) < text.length else { return false }
        return [line.location - 1, NSMaxRange(line)].allSatisfy { place in
            if case .closed? = thing(whole(at: place)) { true } else { false }
        }
    }

    private func whole(at place: Int) -> NSRange { text.lineRange(for: NSRange(location: min(place, text.length), length: 0)) }

    private func words(of line: NSRange) -> NSRange { ImageAtoms.content(of: line, in: text) }

    private func endsWithNewline(_ line: NSRange) -> Bool { NSMaxRange(words(of: line)) < NSMaxRange(line) }
}

extension CaretMap.Line {
    /// The rules every editor shares for `line`: a divider, a link's card and
    /// a line of pictures.
    static func drawn(_ line: NSRange, in text: NSString) -> CaretMap.Line? {
        let words = ImageAtoms.content(of: line, in: text), raw = text.substring(with: words)
        if let pictures = ImageAtoms.pictureLine(words, in: text) { return .things(pictures.map(\.range)) }
        guard EditorSyntax.isRule(raw) || EditorSyntax.cardURL(raw) != nil else { return nil }
        return .things([words])
    }
}
