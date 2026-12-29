import AppKit

/// The words a card opens beside, in the coordinates of their view.
struct LinkGlyphs {
    /// The row the pointer is on, which the card points at.
    let pointed: NSRect
    /// Every row the words wrap over: the card stays up on all of them.
    let rows: [NSRect]
}

/// What a card beside a few words of the note points at: a stand-in over them
/// in the window's own content view. Anchored to the scrolled, flipped text
/// view, a card landed well above its link. The stand-in is nothing to the
/// pointer: it stays where the last card was, and one that took the pointer
/// hid the link under it from the hover and from clicks.
final class GlyphAnchor: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Puts it over `rect` of `view`. False when the view is in no window.
    func cover(_ rect: NSRect, of view: NSView) -> Bool {
        guard let content = view.window?.contentView else { return false }
        if superview !== content { removeFromSuperview(); content.addSubview(self) }
        frame = content.convert(view.convert(rect, to: nil), from: nil)
        return true
    }
}
