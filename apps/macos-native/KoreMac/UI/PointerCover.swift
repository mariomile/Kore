import AppKit

extension NSView {
    /// Whether the pointer of `event` lands on this view (or a view inside
    /// it) and not on something laid over it in the window, such as a Kore
    /// dialog or the Settings card. AppKit hands a view its hover and cursor
    /// events by tracking area, whatever covers it, so every AppKit view that
    /// shows a hover or sets a cursor asks this first: otherwise rows lit up
    /// and the I-beam showed through the type editor (Mario 2026-12-20).
    func pointerLandsHere(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView else { return true }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = content.hitTest(point) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }
}
