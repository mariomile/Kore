import AppKit

/// Where a page is being read: the first line wholly in sight, and how far
/// under the window's top it stands.
struct ReadingPlace {
    fileprivate let line: NSTextLocation
    fileprivate let offset: CGFloat
    /// The text's length when it was taken: once words are written, `line` is
    /// another line.
    fileprivate let length: Int
    /// Where the page is scrolled to keep it.
    fileprivate var scroll: CGFloat
}

/// A page whose lines wrap again keeps the line being read where it was, for
/// as long as the reader leaves the page there.
extension MacNoteTextView {
    /// The longest note, in characters, laid out whole each time its lines
    /// wrap again. A longer one stays where it is scrolled, over other lines,
    /// but for the way out of a zoom, which lays out only the line it goes to.
    static let heldLength = 60_000

    /// Nil at the page's top, which the header holds in place by itself, and
    /// in a row of a longer page, which scrolls nothing.
    var readingPlace: ReadingPlace? {
        guard !embedded, let clip = enclosingScrollView?.contentView, let manager = textLayoutManager,
              let content = manager.textContentManager else { return nil }
        let top = clip.bounds.minY - textContainerOrigin.y
        guard top > 0, let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: top)) else { return nil }
        var place: ReadingPlace?
        manager.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: []) { fragment in
            for line in fragment.textLineFragments {
                guard let start = content.location(fragment.rangeInElement.location, offsetBy: line.characterRange.location) else { continue }
                let offset = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY - top
                place = ReadingPlace(line: start, offset: offset, length: string.utf16.count, scroll: clip.bounds.minY)
                if offset >= 0 { return false }
            }
            return true
        }
        return place
    }

    /// Where the paragraph at the view's top third starts. Asked of the text's
    /// own layout: AppKit's `characterIndexForInsertion` hit-tests the whole
    /// window first, every row under the text included.
    var readingOffset: Int? {
        let visible = visibleRect
        guard visible.height > 0, let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        let point = CGPoint(x: 0, y: visible.minY + visible.height / 3 - textContainerOrigin.y)
        var paragraph = fragment(at: point)?.rangeInElement.location
        // After a jump the text there may not be laid out yet.
        if paragraph == nil, point.y >= 0, point.y < layout.usageBoundsForTextContainer.maxY {
            layout.textViewportLayoutController.layoutViewport()
            paragraph = fragment(at: point)?.rangeInElement.location
        }
        guard let paragraph else { return point.y < 0 ? 0 : string.utf16.count }
        return content.offset(from: content.documentRange.location, to: paragraph)
    }

    /// Scrolls the page so the line it holds is back at its place. The note is
    /// laid out whole first, unless it is very long. TextKit only guesses the
    /// height of lines it has not laid out: guessed above, the page slides
    /// under the reader once it learns it; guessed below, a scroll can jump
    /// over hundreds of lines.
    func keepPlace() {
        guard var place = heldPlace, !isLayingOut, let scroll = enclosingScrollView, let layout = textLayoutManager else { return }
        guard string.utf16.count == place.length else { heldPlace = nil; return }
        let clip = scroll.contentView
        layingOut {
            for _ in 0..<4 {
                layOut(for: place.line, in: layout)
                guard let away = distance(from: place), abs(away) > 0.5 else { break }
                clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(0, clip.bounds.minY + away)))
                // First as tall as the text, or the scroll is cut short.
                sizeToFit()
                layout.textViewportLayoutController.layoutViewport()
            }
        }
        place.scroll = clip.bounds.minY
        heldPlace = place
        scroll.reflectScrolledClipView(clip)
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
        guard let content = textLayoutManager?.textContentManager else { return nil }
        let start = content.offset(from: content.documentRange.location, to: place.line)
        let written = string.utf16.count - place.length
        guard written != 0, let zoom, start > zoom.location else { return start }
        return start >= NSMaxRange(zoom) - written ? start + written : zoom.location
    }

    /// Goes to the line that starts at `offset`, where `place` had it on the
    /// page, and holds it there.
    func goBack(to place: ReadingPlace, at offset: Int) {
        guard let content = textLayoutManager?.textContentManager,
              let line = content.location(content.documentRange.location, offsetBy: min(offset, string.utf16.count)) else { return }
        heldPlace = ReadingPlace(line: line, offset: place.offset, length: string.utf16.count, scroll: place.scroll)
        keepPlace()
    }

    /// Lays out what `line` needs to be found: the note, or in a very long one
    /// the line itself.
    private func layOut(for line: NSTextLocation, in layout: NSTextLayoutManager) {
        let document = layout.documentRange
        guard string.utf16.count > Self.heldLength else { return layout.ensureLayout(for: document) }
        let next = layout.location(line, offsetBy: 1) ?? document.endLocation
        if let range = NSTextRange(location: line, end: next) { layout.ensureLayout(for: range) }
    }

    /// How far the held line stands from its place.
    private func distance(from place: ReadingPlace) -> CGFloat? {
        guard let clip = enclosingScrollView?.contentView, let layout = textLayoutManager,
              let content = layout.textContentManager, let fragment = layout.textLayoutFragment(for: place.line) else { return nil }
        let start = content.offset(from: fragment.rangeInElement.location, to: place.line)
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
