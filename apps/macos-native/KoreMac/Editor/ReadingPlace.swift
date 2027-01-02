import AppKit

/// Where a page is being read: the first line wholly in sight, and how far
/// under the window's top it stands.
struct ReadingPlace {
    /// Where the line starts in the text.
    fileprivate var line: Int
    fileprivate let offset: CGFloat
    /// The text's length when it was taken: once words are written, `line` is
    /// another line.
    fileprivate var length: Int
    /// Where the page is scrolled to keep it.
    fileprivate var scroll: CGFloat
    /// The note is laid out whole to keep it, which no key has time for, nor
    /// a very long note.
    fileprivate(set) var isWhole = true
    /// How far the page could scroll when it ended before the line was back at
    /// its place: until that changes, it has no further to go.
    fileprivate var end: CGFloat?

    /// The same place, with the note laid out whole to keep it.
    var whole: ReadingPlace {
        var place = self
        place.isWhole = true
        return place
    }

    /// An edit over the line moves it along.
    mutating func move(withEditAt location: Int, removed: Int, by delta: Int) {
        length += delta
        if location < line { line = max(location, line + (location + removed <= line ? delta : 0)) }
    }
}

/// A page whose lines wrap again keeps the line being read where it was, for
/// as long as the reader leaves the page there.
extension MacNoteTextView {
    /// The longest note, in characters, laid out whole each time its lines
    /// wrap again. A longer one stays where it is scrolled, over other lines,
    /// but for the way out of a zoom, which lays out only the line it goes to.
    static let heldLength = 60_000

    /// How far over the line being read, in characters, lines that moved or
    /// changed are laid out again at once: as far as a key has time for. The
    /// height of those further up stays a guess.
    static let settledLength = 3_000

    /// Nil at the page's top, which the header holds in place by itself, and in
    /// a row of a longer page, which scrolls nothing.
    var readingPlace: ReadingPlace? {
        guard !embedded, let clip = enclosingScrollView?.contentView, let manager = textLayoutManager,
              let length = textStorage?.length else { return nil }
        let top = clip.bounds.minY - textContainerOrigin.y
        guard top > 0, let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: top)) else { return nil }
        var place: ReadingPlace?
        manager.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: []) { fragment in
            for line in fragment.textLineFragments {
                let start = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location) + line.characterRange.location
                let offset = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY - top
                place = ReadingPlace(line: start, offset: offset, length: length, scroll: clip.bounds.minY)
                if offset >= 0 { return false }
            }
            return true
        }
        return place
    }

    /// Taken before the first edit of a key: once the text has changed,
    /// TextKit has let go of the lines and names another one, or none.
    func holdBeforeEdit() {
        guard placeBeforeEdit == nil, let place = readingPlace else { return }
        placeBeforeEdit = place
        DispatchQueue.main.async { [weak self] in self?.placeBeforeEdit = nil }
    }

    /// Runs `write`, which makes `change` in one go: another writer's words, or
    /// the note's own with a property changed. The line being read stays, found
    /// again in the new text. A page left at its old scroll could stand under
    /// the text's end, blank.
    func keepingPlace(writing change: TextChange, _ write: () -> Void) {
        let isOnScreen = window != nil && !isHiddenOrHasHiddenAncestor
        let text = change.text, was = isOnScreen ? shownPlace : placeLeft, line = was.map { change.line($0.line) }
        let isShorter = MacMarkdownStyler.shownLength(text as NSString) < MacMarkdownStyler.shownLength(string as NSString)
        write()
        guard var place = was, let line, string == text, let layout = textLayoutManager else { return }
        // Lines still to be styled show their Markdown, and take other rows.
        styler?.styleTail(through: line + MacMarkdownStyler.firstChars)
        // Lines under the ones taken out stand where they were until TextKit
        // lays them out again, and a page can stop under them all: a guess
        // from there was seen never to come back. No key waits for this, and
        // nothing less will do: laid out only near the line being read, the
        // page moved, or stood with a gap of screens between two lines.
        place.isWhole = place.isWhole || isShorter
        if place.isWhole { layout.invalidateLayout(for: layout.documentRange) }
        place.line = line
        place.length = (text as NSString).length
        if isOnScreen { goBack(to: place) } else { placeLeft = place }
    }

    /// The page leaves the screen (another tab, another day). TextKit lets go
    /// of the lines of a view nobody sees, and guesses their height again.
    func leavePlace() { placeLeft = placeLeft ?? shownPlace }

    /// The page is back on screen, at the line it was left at.
    func goBackToPlaceLeft() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, let place = placeLeft else { return }
        placeLeft = nil
        goBack(to: place)
    }

    private func goBack(to place: ReadingPlace) {
        guard textStorage?.length == place.length else { return }
        if place.isWhole { goBack(to: place, at: place.line, layingOutWhole: true) } else { hold(place, layingOutFrom: max(0, place.line - Self.settledLength)) }
        // With no lines left from there on, the page stops at its own end.
        guard let scroll = enclosingScrollView, let layout = textLayoutManager else { return }
        sizeToFit()
        let clip = scroll.contentView, end = clip.constrainBoundsRect(clip.bounds).origin
        guard end.y < clip.bounds.minY - 0.5 else { return }
        heldPlace = nil
        clip.setBoundsOrigin(end)
        scroll.reflectScrolledClipView(clip)
        layout.textViewportLayoutController.layoutViewport()
    }

    /// The page goes to a place of its own: no line it was read at comes back.
    func forgetPlace() {
        heldPlace = nil
        placeLeft = nil
    }

    /// Lays out again the lines an edit moved elsewhere. Those over the screen
    /// are laid out at once too, as far as a key has time for, and the line
    /// being read stays: AppKit would look for the caret on guessed heights.
    func settleLines() {
        guard let styler, let textStorage, let first = styler.movedLines.map(\.location).min() else { return }
        styler.settle(in: textStorage)
        guard let place = placeBeforeEdit, place.length == textStorage.length, first < place.line,
              let clip = enclosingScrollView?.contentView else { return }
        let hasScrolled = abs(clip.bounds.minY - place.scroll) > 0.5
        hold(place, layingOutFrom: max(first, place.line - Self.settledLength))
        // An undo had already gone to its caret.
        if hasScrolled { scrollRangeToVisible(selectedRange()) }
    }

    /// Brings a place back with the lines over it laid out from `start` on, and
    /// holds it until the next scroll: TextKit corrects their heights once more
    /// in its next layout, and guesses those further up again.
    private func hold(_ place: ReadingPlace, layingOutFrom start: Int) {
        guard let layout = textLayoutManager,
              let first = layout.location(layout.documentRange.location, offsetBy: min(start, place.line)),
              let line = layout.location(layout.documentRange.location, offsetBy: place.line) else { return }
        var held = place
        bring(&held, back: NSTextRange(location: first, end: line))
        held.isWhole = false
        heldPlace = held
    }

    /// Where the first paragraph in the window starts, or the first TextKit has
    /// on screen when the page has just jumped elsewhere.
    var windowStart: Int? {
        guard !embedded, let clip = enclosingScrollView?.contentView else { return nil }
        let top = clip.bounds.minY - textContainerOrigin.y
        return top > 0 ? shownParagraph(at: top) ?? embedRange?.location : nil
    }

    /// Styles the lines the caret left or entered over the window's top, as
    /// they come near it. The paragraph at the window's top stays: a line that
    /// hides its Markdown again may take a row less, and pulls the words under
    /// it up when it waits to be that paragraph itself.
    func settleUnseenLines() {
        // Styled now, words an input method is composing lose their underline.
        guard let styler, let textStorage, styler.hasUnseenLines, !hasMarkedText(), let layout = textLayoutManager else { return }
        // After a jump the lines there are not on screen yet.
        if shownPlace == nil { layout.textViewportLayoutController.layoutViewport() }
        guard let shown = embedRange else { return }
        // Whole paragraphs: one that is styled is also laid out from its start.
        let near = (textStorage.string as NSString)
            .paragraphRange(for: NSRange(max(0, shown.location - Self.settledLength)..<NSMaxRange(shown)))
        guard styler.hasUnseenLines(in: near) else { return }
        let place = shownPlace
        styler.styleUnseenLines(in: near, of: textStorage)
        if let place { hold(place, layingOutFrom: near.location) }
        updateFocusVeil()
    }

    /// Where the page is being read by the lines last put on screen, so also
    /// right after an edit. Nil at the page's top, as `readingPlace`.
    private var shownPlace: ReadingPlace? {
        guard !embedded, let clip = enclosingScrollView?.contentView, let length = textStorage?.length else { return nil }
        let top = clip.bounds.minY - textContainerOrigin.y
        guard top > 0, let line = shownParagraph(at: top, withWords: true) else { return nil }
        func place(_ offset: CGFloat) -> ReadingPlace { ReadingPlace(line: line, offset: offset, length: length, scroll: clip.bounds.minY, isWhole: false) }
        return distance(from: place(0)).map(place)
    }

    /// Where the paragraph at the view's top third starts, or the text's end
    /// when the text stops above it. Read off the lines on screen: TextKit
    /// guesses its way to a point in the text, and for one under a note that
    /// had just got shorter it was seen never to come back.
    var readingOffset: Int? {
        let visible = visibleRect
        guard visible.height > 0, let layout = textLayoutManager, let length = textStorage?.length else { return nil }
        let third = visible.minY + visible.height / 3 - textContainerOrigin.y
        guard third >= 0 else { return 0 }
        if let shown = shownParagraph(at: third) { return shown }
        // After a jump the lines there are not on screen yet.
        layout.textViewportLayoutController.layoutViewport()
        return shownParagraph(at: third) ?? length
    }

    /// Where the paragraph at `height` in the text starts, of those TextKit
    /// last put on screen, or the text's end when they reach it above there.
    /// `withWords`: one whose words all stand over it gives way to the next,
    /// or lines written between the two would push down what is being read.
    private func shownParagraph(at height: CGFloat, withWords: Bool = false) -> Int? {
        guard let layout = textLayoutManager, let shown = embedRange,
              let first = layout.location(layout.documentRange.location, offsetBy: shown.location) else { return nil }
        var isBelowFirst = false, found: Int?
        layout.enumerateTextLayoutFragments(from: first, options: .ensuresLayout) { fragment in
            guard let start = fragment.paragraphStart, start < NSMaxRange(shown) else { return false }
            let frame = fragment.layoutFragmentFrame, words = withWords ? fragment.textLineFragments.last?.typographicBounds.maxY : nil
            isBelowFirst = isBelowFirst || frame.minY <= height
            if frame.maxY > height { found = start }
            return frame.minY + (words ?? frame.height) <= height
        }
        guard isBelowFirst else { return nil }
        return found ?? (NSMaxRange(shown) == textStorage?.length ? textStorage?.length : nil)
    }

    /// Scrolls the page so the line it holds is back at its place. The note is
    /// laid out whole first, but for a key or a very long note. TextKit only
    /// guesses the height of lines it has not laid out: guessed above, the page
    /// slides under the reader once it learns it; guessed below, a scroll can
    /// jump over hundreds of lines.
    func keepPlace() {
        guard var place = heldPlace, !isLayingOut, let scroll = enclosingScrollView, let layout = textLayoutManager else { return }
        guard textStorage?.length == place.length else { heldPlace = nil; return }
        bring(&place, back: place.isWhole ? layout.documentRange : nil)
        heldPlace = place
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Scrolls the page so the line is at its place, once `lines` are laid out,
    /// or to the page's end when that comes first.
    private func bring(_ place: inout ReadingPlace, back lines: NSTextRange?) {
        guard let clip = enclosingScrollView?.contentView, let layout = textLayoutManager else { return }
        var furthest: CGFloat { frame.height - clip.bounds.height }
        layingOut {
            for _ in 0..<4 {
                if let lines { layout.ensureLayout(for: lines) }
                guard let away = distance(from: place) else { break }
                guard abs(away) > 0.5 else { place.end = nil; break }
                let top = max(0, clip.bounds.minY + away)
                if away > 0, let end = place.end {
                    sizeToFit()
                    if abs(end - furthest) < 0.5 { break }
                }
                makeRoom(downTo: top + clip.bounds.height)
                clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: top))
                layout.textViewportLayoutController.layoutViewport()
                // As tall as the text, now that the lines there are on screen.
                sizeToFit()
                guard clip.bounds.minY < top - 0.5 else { continue }
                layout.textViewportLayoutController.layoutViewport()
                sizeToFit()
                place.end = furthest
            }
        }
        place.scroll = clip.bounds.minY
    }

    /// Runs `change`, a new height for the card at `frame`: when the card is
    /// above the window's top, the line being read stays where it is. A card
    /// in sight is what is being used: its own top stays.
    func keepingPlace(under frame: NSRect, _ change: () -> Void) {
        let isAbove = enclosingScrollView.map { frame.maxY <= $0.contentView.bounds.minY } ?? false
        heldPlace = isAbove ? heldPlace ?? readingPlace : nil
        change()
        keepPlace()
    }

    /// Where `place`'s line starts in the text now, once `zoom` was written in:
    /// a line after the block moved with it, one inside may be gone, and the
    /// block's first stands for it.
    func offset(of place: ReadingPlace, writtenIn zoom: NSRange?) -> Int? {
        guard let length = textStorage?.length else { return nil }
        let written = length - place.length
        guard written != 0, let zoom, place.line > zoom.location else { return place.line }
        return place.line >= NSMaxRange(zoom) - written ? place.line + written : zoom.location
    }

    /// Goes to the line that starts at `offset`, where `place` had it on the
    /// page, and holds it there. `layingOutWhole`: once, also a note too long
    /// to be held whole.
    func goBack(to place: ReadingPlace, at offset: Int, layingOutWhole: Bool = false) {
        guard let length = textStorage?.length else { return }
        let isHeldWhole = length <= Self.heldLength
        heldPlace = ReadingPlace(line: min(offset, length), offset: place.offset, length: length, scroll: place.scroll,
                                 isWhole: isHeldWhole || layingOutWhole)
        keepPlace()
        heldPlace?.isWhole = isHeldWhole
    }

    /// How far the held line stands from its place.
    private func distance(from place: ReadingPlace) -> CGFloat? {
        guard let clip = enclosingScrollView?.contentView, let layout = textLayoutManager,
              let at = layout.location(layout.documentRange.location, offsetBy: place.line) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: at))
        guard let fragment = layout.textLayoutFragment(for: at) else { return nil }
        let start = layout.offset(from: fragment.rangeInElement.location, to: at)
        let line = fragment.textLineFragments.last { $0.characterRange.location <= start }
        let top = fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0) + textContainerOrigin.y
        return top - place.offset - clip.bounds.minY
    }

    /// The first scroll that isn't the page's own layout lets the line go.
    /// While the window's edge is pulled nobody scrolls: once the lines have
    /// wrapped, AppKit moves the page to where the shorter one ended, and it
    /// goes back to its line.
    func releasePlace() {
        guard !inLiveResize else { return keepPlace() }
        guard let place = heldPlace, !isLayingOut, let clip = enclosingScrollView?.contentView,
              abs(clip.bounds.minY - place.scroll) > 0.5 else { return }
        heldPlace = nil
    }
}
