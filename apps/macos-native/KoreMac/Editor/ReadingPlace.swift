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

    /// Scrolls the page so the line it holds is back at its place. The text
    /// above is laid out first: TextKit only guesses the height of lines it
    /// has not laid out, and the page slides under the reader when it learns it.
    func keepPlace() {
        guard var place = heldPlace, !isLayingOut, let scroll = enclosingScrollView, let layout = textLayoutManager,
              let above = NSTextRange(location: layout.documentRange.location, end: place.line) else { return }
        guard string.utf16.count == place.length else { heldPlace = nil; return }
        let clip = scroll.contentView
        layingOut {
            // The page is made tall enough for the line's place before TextKit
            // lays the screen out: cut short, it would lay out other lines, and
            // it goes on taking lines laid out in a wrong place for the ones
            // that belong there, jumping over all those between.
            for _ in 0..<4 {
                layout.ensureLayout(for: above)
                layout.ensureLayout(for: NSTextRange(location: place.line))
                guard let away = distance(from: place), abs(away) > 0.5 else { break }
                clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(0, clip.bounds.minY + away)))
                sizeToFit()
                layout.textViewportLayoutController.layoutViewport()
            }
        }
        place.scroll = clip.bounds.minY
        heldPlace = place
        scroll.reflectScrolledClipView(clip)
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
    func releasePlace() {
        guard let place = heldPlace, !isLayingOut, let clip = enclosingScrollView?.contentView,
              abs(clip.bounds.minY - place.scroll) > 0.5 else { return }
        heldPlace = nil
    }
}
