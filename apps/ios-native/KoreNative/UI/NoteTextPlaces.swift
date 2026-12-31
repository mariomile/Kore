import UIKit

// Where the note's text is on the page: its paragraphs and rows, its end, the
// words under a finger and the letters a caret stands with.

extension NoteTextView {
    /// True when every character of `range` is drawn hidden.
    func isHidden(_ range: NSRange) -> Bool {
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return false }
        var hidden = true
        textStorage.enumerateAttributes(in: range) { attributes, _, stop in
            let font = attributes[.font] as? UIFont
            let clear = (attributes[.foregroundColor] as? UIColor) == .clear
            if !((font.map { $0.pointSize < 1 } ?? false) || clear) { hidden = false; stop.pointee = true }
        }
        return hidden
    }

    /// The characters on screen, and about `margin` more on each side; nil
    /// before the first layout.
    func textOnScreen(around margin: Int) -> NSRange? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let length = textStorage.length
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        guard start != NSNotFound, end != NSNotFound else { return nil }
        let from = min(max(0, start - margin), length)
        return NSRange(location: from, length: min(length, max(from, end + margin)) - from)
    }

    /// The bottom of the paragraph that ends at `offset`, nil while it waits
    /// for its layout (its place reads zero until then).
    func laidOutBottom(before offset: Int) -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let last = content.location(content.documentRange.location, offsetBy: offset - 1),
              let fragment = layout.textLayoutFragment(for: last), fragment.state == .layoutAvailable else { return nil }
        return fragment.layoutFragmentFrame.maxY
    }

    /// The bottom of the last line (an empty last line included), in the text
    /// container. The lines on screen are laid out first: TextKit keeps the
    /// old places of those under an edit until then.
    func lastLineBottom() -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        if let shown = layout.textViewportLayoutController.viewportRange { layout.ensureLayout(for: shown) }
        var end: CGFloat?
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            end = fragment.layoutFragmentFrame.minY + Self.bottom(of: fragment)
            return false
        }
        return end
    }

    /// A paragraph's height, the note's empty last line under it included.
    static func bottom(of fragment: NSTextLayoutFragment) -> CGFloat {
        fragment.emptyLastLine(height: MarkdownStyler.lineHeight)?.maxY ?? fragment.layoutFragmentFrame.height
    }

    /// Where the lines laid out on screen end on the page; nil once they
    /// reach the note's own end.
    var laidOutFoot: CGFloat? {
        guard let shown = textOnScreen(around: 0), shown.length > 0, NSMaxRange(shown) < textStorage.length else { return nil }
        return laidOutBottom(before: NSMaxRange(shown)).map { $0 + textContainerInset.top }
    }

    /// Where the words of the line holding `range` are, in view coordinates:
    /// their box, the middle of the letters in their first row and in their
    /// last, and where that one ends (after the chevron of a heading that
    /// folds). Past the screen TextKit reads zero or guesses: the paragraphs'
    /// own heights say where.
    func words(of range: NSRange) -> (box: CGRect, firstMidY: CGFloat, lastMidY: CGFloat, end: CGFloat)? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        let shown = textOnScreen(around: 0).map { NSLocationInRange(range.location, $0) } ?? false
        let top = shown ? nil : fill.map { $0.heights.above(range.location) + drift }
        var found: (CGRect, CGFloat, CGFloat, CGFloat)?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let origin = CGPoint(x: fragment.layoutFragmentFrame.minX + textContainerInset.left, y: (top ?? fragment.layoutFragmentFrame.minY) + textContainerInset.top)
            if let row = fragment as? MarkerFragment, let cells = row.card?.cells, let corner = row.cellsOrigin {
                // A table's row drawn in cells: their words, not its folded line.
                let boxes = cells.letterRects(of: NSRange(location: 0, length: range.length)).map { $0.offsetBy(dx: origin.x + corner.x, dy: origin.y + corner.y) }
                // A row with no words still has its room: a table can start with an empty header.
                let room = CGRect(x: origin.x + corner.x, y: origin.y + corner.y, width: 0, height: cells.height)
                let first = boxes.first ?? room, last = boxes.last ?? room
                found = (boxes.dropFirst().reduce(first) { $0.union($1) }, first.midY, last.midY, last.maxX)
                return false
            }
            let rows = fragment.ownLines
            guard let first = rows.first, let last = rows.last else { return false }
            let end = (fragment as? MarkerFragment)?.foldFrame?.maxX ?? last.typographicBounds.maxX
            let box = rows.dropFirst().reduce(first.typographicBounds) { $0.union($1.typographicBounds) }.offsetBy(dx: origin.x, dy: origin.y)
            // A first row as tall as a picture has its middle at its top.
            let head = first.typographicBounds
            let firstMidY = first.lettersDrop.map { head.midY + $0 } ?? head.minY + AgentInkMark.side / 2
            found = (box, firstMidY + origin.y, last.lettersMidY + origin.y, end + origin.x)
            return false
        }
        return found
    }

    /// Lays out the lines on screen now. Restyled, they wait for the next pass
    /// and their place reads zero until then: a mark stood over the title.
    func layOutShown() {
        textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    /// Where the laid-out line holding `range` ends, in the text container.
    func lineBottom(_ range: NSRange) -> CGFloat? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        var bottom: CGFloat?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            // The title's line, without the room left under it.
            bottom = fragment.layoutFragmentFrame.minY + (fragment.ownLines.last.map { $0.typographicBounds.maxY } ?? fragment.layoutFragmentFrame.height)
            return false
        }
        return bottom
    }

    /// The final empty line's bottom in view coordinates.
    func emptyLastLineBottom() -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        var bottom: CGFloat?
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresExtraLineFragment]) { fragment in
            bottom = fragment.emptyLastLine(height: MarkdownStyler.lineHeight).map { fragment.layoutFragmentFrame.minY + $0.maxY + textContainerInset.top }
            return false
        }
        return bottom
    }

    /// The place for a finger at `point`, where `closest` is the text view's own.
    /// A touch in the room between two blocks belongs to the nearer one, a
    /// card counting from edge to edge. UIKit gives some of it (the last
    /// points under an X post's card) to the note's end or to the next card.
    func placeTapped(_ point: CGPoint, closest: (CGPoint) -> UITextPosition?) -> UITextPosition? {
        if let twice = placeTappedTwice(point) { return twice }
        // On a table row whose words wrap, the words drawn there.
        if let cell = placeInCells(at: point) { return cell }
        let position = closest(point)
        if let position, let cell = placeInRow(position, at: point) { return cell }
        guard let position, let near = nearestRow(to: point.y) else { return position }
        let answer = offset(from: beginningOfDocument, to: position)
        let atEnd = answer == textStorage.length && near.distance > 0
        guard !near.underNote, atEnd || near.inCard || isInCard(answer), !NSLocationInRange(answer, near.paragraph) else { return position }
        if let there = closest(CGPoint(x: point.x, y: near.y)),
           NSLocationInRange(offset(from: beginningOfDocument, to: there), near.paragraph) { return there }
        // UIKit can miss a line it is asked for right after the text rewraps.
        let text = textStorage.string as NSString, end = NSMaxRange(near.paragraph)
        let ended = end > near.paragraph.location && text.character(at: end - 1) == 10
        return self.position(from: beginningOfDocument, offset: ended ? end - 1 : end) ?? position
    }

    /// The line on screen nearest to a height: its middle, how far it (or its
    /// card) is, its paragraph, whether that is in a card, and whether the
    /// height is on the page under the note's last block.
    struct NearestRow {
        let y, distance: CGFloat
        let paragraph: NSRange
        let inCard, underNote: Bool
    }

    func isInCard(_ offset: Int) -> Bool {
        guard offset < textStorage.length else { return false }
        return (textStorage.attribute(.koreCard, at: offset, effectiveRange: nil) as? CardPart)?.filled == true
    }

    func nearestRow(to y: CGFloat) -> NearestRow? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        var start = layout.textViewportLayoutController.viewportRange?.location ?? layout.documentRange.location
        // A viewport that has not followed the page yet starts below the touch.
        if let first = layout.textLayoutFragment(for: start), first.layoutFragmentFrame.minY + textContainerInset.top > y { start = layout.documentRange.location }
        let away = { (top: CGFloat, bottom: CGFloat) in max(top - y, y - bottom, 0) }
        var nearest: (fragment: NSTextLayoutFragment, row: CGFloat, distance: CGFloat, inCard: Bool)?
        // Up to the touch only. A line that lost its layout has no rows to be near.
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let top = fragment.layoutFragmentFrame.minY + textContainerInset.top
            let marker = fragment as? MarkerFragment, card = marker?.card.flatMap { $0.filled ? $0 : nil }
            let rows = (card == nil ? fragment.textLineFragments[...] : marker?.ownLines ?? []).map { $0.typographicBounds.offsetBy(dx: 0, dy: top) }
            guard let row = rows.min(by: { away($0.minY, $0.maxY) < away($1.minY, $1.maxY) }) else { return true }
            var distance = away(row.minY, row.maxY)
            if let marker, let card { distance = away(top + (card.first ? card.marginAbove : 0), top + marker.cardHeight(card)) }
            if distance < nearest?.distance ?? .infinity { nearest = (fragment, row.midY, distance, card != nil) }
            return top < y
        }
        guard let nearest else { return nil }
        let range = nearest.fragment.rangeInElement, from = content.offset(from: content.documentRange.location, to: range.location)
        return NearestRow(y: nearest.row, distance: nearest.distance,
                          paragraph: NSRange(location: from, length: content.offset(from: range.location, to: range.endLocation)),
                          inCard: nearest.inCard,
                          underNote: nearest.distance > 0 && y > nearest.row && range.endLocation.compare(layout.documentRange.endLocation) == .orderedSame)
    }

    /// The font of the letters a caret stands with: the next letter's, and at a
    /// line's end the tallest in that line, so a small footnote or code word
    /// there doesn't shrink it. The break only counts on a line with no letters:
    /// it keeps the body's font, which gave a heading a caret of another height
    /// after its last letter. A hidden marker's collapsed font says nothing:
    /// what is typed next then.
    func lettersFont(at offset: Int) -> UIFont? {
        let text = textStorage.string as NSString
        let next = offset < text.length ? textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont : nil
        var tallest: UIFont?
        if offset == text.length || text.character(at: offset) == 10 {
            let start = text.lineRange(for: NSRange(location: offset, length: 0)).location
            textStorage.enumerateAttribute(.font, in: NSRange(location: start, length: offset - start)) { value, _, _ in
                guard let font = value as? UIFont, font.pointSize > 1, font.lineHeight > tallest?.lineHeight ?? 0 else { return }
                tallest = font
            }
        }
        let typed = typingAttributes[.font] as? UIFont
        return tallest ?? [next, typed].compactMap { $0 }.first { $0.pointSize > 1 } ?? typed.map { _ in Tokens.prose(Tokens.bodySize) }
    }

    /// The place the tap under way puts the caret, as UIKit does: the end of
    /// the word under it (its start, on its first letter), else the closest
    /// place to it.
    func tapPosition() -> UITextPosition? {
        guard let touch = scroll.touch, scroll.isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let closest = outOfMarker(found) ?? found
        guard let word = tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.backward)) else { return closest }
        return offset(from: word.start, to: closest) <= 1 ? word.start : word.end
    }

    /// Whether a finger came down on `line` just now.
    func isTapped(on line: NSRange) -> Bool {
        guard let touch = scroll.touch, scroll.isTapped, let place = closestPosition(to: touch.point) else { return false }
        let found = offset(from: beginningOfDocument, to: place)
        return NSLocationInRange(found, line) || found == NSMaxRange(line) && found == textStorage.length
    }

    /// The first of the line's words when `place` is in a marker out of sight
    /// before them, where no finger puts the caret, as on the Mac: a letter
    /// written before the hidden `# ` of a title makes it plain text. Nil
    /// elsewhere; the caret's own line shows its marker, text like any other.
    func outOfMarker(_ place: UITextPosition) -> UITextPosition? {
        let at = offset(from: beginningOfDocument, to: place)
        let line = NoteLine(at: at, in: textStorage.string as NSString), start = line.range.location
        guard at < line.words, isHidden(NSRange(location: start, length: line.words - start)) else { return nil }
        return position(from: beginningOfDocument, offset: line.words)
    }

    /// The first tap opens the line's Markdown, which moves its words under the
    /// finger: a second one there is still for the word the first one was on.
    func keepPlace(of point: CGPoint, at time: TimeInterval, onText: Bool) {
        // Asked more than once for the same touch.
        if let firstTap, firstTap.time == time { return }
        if onText, let first = firstTap, time - first.time < 0.5, near(first.point, point) {
            first.time = time
            first.isTwice = true
            return
        }
        firstTap = nil
        guard onText, let place = closestPosition(to: point) else { return }
        let at = offset(from: beginningOfDocument, to: place)
        let hiddenID = NoteLine(at: at, in: textStorage.string as NSString).id.flatMap { isHidden($0) ? $0 : nil }
        firstTap = FirstTap(point: point, offset: at, hiddenID: hiddenID, time: time)
    }

    func placeTappedTwice(_ point: CGPoint) -> UITextPosition? {
        guard let firstTap, firstTap.isTwice, near(firstTap.point, point), firstTap.offset <= textStorage.length else { return nil }
        return position(from: beginningOfDocument, offset: firstTap.offset)
    }

    private func near(_ one: CGPoint, _ other: CGPoint) -> Bool { hypot(one.x - other.x, one.y - other.y) < 24 }

    /// The end of the line a finger came down past, when `place` is the next
    /// block's first word: UIKit goes to a word's edge, and from the marks a line
    /// ends with, out of sight (`==`, `]]`), the nearest one is there. Nil elsewhere.
    func backToTappedLine(_ place: UITextPosition) -> UITextPosition? {
        guard let touch = scroll.touch, scroll.isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let text = textStorage.string as NSString, from = offset(from: beginningOfDocument, to: found), to = offset(from: beginningOfDocument, to: place)
        let line = NoteLine(at: from, in: text), next = NoteLine(at: to, in: text), end = NSMaxRange(line.range)
        let words = position(from: beginningOfDocument, offset: line.wordsEnd)
        // Nor does it stop in the `^id` that was out of sight past the words.
        if let hiddenID = firstTap?.hiddenID, hiddenID == line.id, to > line.wordsEnd, to <= line.end { return words }
        guard line.wordsEnd > line.words, from <= line.end, next.range.location >= end, to <= next.words,
              BlockGaps.isBlank(text, NSRange(location: end, length: next.range.location - end)),
              from == line.end || isHidden(NSRange(location: from, length: line.end - from)) else { return nil }
        return words
    }

    /// The place in the cell a finger came down on, when `place` is in none of
    /// its words: UIKit goes to a word's edge, and past a pipe out of sight is
    /// another cell's. Nil elsewhere.
    func backToTappedCell(_ place: UITextPosition) -> UITextPosition? {
        guard let touch = scroll.touch, scroll.isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let from = offset(from: beginningOfDocument, to: found), to = offset(from: beginningOfDocument, to: place)
        guard let line = tableLine(at: from), let words = cellsOnLine(line, caret: nil)?.last(where: { $0.cell.location <= from })?.words else { return nil }
        return to >= words.location && to <= NSMaxRange(words) ? position(from: beginningOfDocument, offset: outOfMarks(to)) : found
    }
}
