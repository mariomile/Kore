import AppKit

/// Where a page is being read: the first line wholly in sight, and how far
/// under the window's top it stands.
struct ReadingPlace {
    fileprivate let line: NSTextLocation
    fileprivate let offset: CGFloat
}

/// A page whose lines wrap again keeps the line being read where it was.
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
                place = ReadingPlace(line: start, offset: offset)
                if offset >= 0 { return false }
            }
            return true
        }
        return place
    }

    /// Scrolls the page back to `place`. The text above it is laid out first:
    /// TextKit only guesses the height of lines it has not laid out, and the
    /// page would slide under the reader each time it learnt one.
    func keep(_ place: ReadingPlace) {
        guard let scroll = enclosingScrollView, let manager = textLayoutManager, let content = manager.textContentManager,
              let above = NSTextRange(location: manager.documentRange.location, end: place.line) else { return }
        manager.ensureLayout(for: above)
        manager.ensureLayout(for: NSTextRange(location: place.line))
        guard let fragment = manager.textLayoutFragment(for: place.line) else { return }
        let start = content.offset(from: fragment.rangeInElement.location, to: place.line)
        let line = fragment.textLineFragments.last { $0.characterRange.location <= start }
        let top = fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0) - place.offset + textContainerOrigin.y
        let clip = scroll.contentView
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(0, top)))
        manager.textViewportLayoutController.layoutViewport()
        sizeToFit()
        scroll.reflectScrolledClipView(clip)
    }
}
