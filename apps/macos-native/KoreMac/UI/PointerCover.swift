import AppKit
import SwiftUI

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

extension View {
    /// `.onHover` for what stands on a page. Every page is a hosting view of
    /// its own inside the window's, and on macOS 27.3 SwiftUI's own hover
    /// never fired there: the outline rail, a mention's Link and an agent's
    /// mark stayed shut under the pointer. AppKit's tracking areas do fire.
    func onPointer(_ change: @escaping (Bool) -> Void) -> some View {
        background(PointerSense(change: change))
    }
}

private struct PointerSense: NSViewRepresentable {
    let change: (Bool) -> Void

    func makeNSView(context: Context) -> Sensor { Sensor() }
    func updateNSView(_ view: Sensor, context: Context) { view.change = change }

    final class Sensor: NSView {
        var change: ((Bool) -> Void)?
        private var over = false {
            didSet { if over != oldValue { change?(over) } }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
            // Scrolled away from under a pointer at rest.
            guard over, let window else { return }
            if !visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { over = false }
        }

        override func mouseEntered(with event: NSEvent) { over = lands(event) }
        override func mouseMoved(with event: NSEvent) { over = lands(event) }
        override func mouseExited(with event: NSEvent) { over = false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { over = false }
        }

        /// The pointer is on this page, not on a card laid over the window.
        private func lands(_ event: NSEvent) -> Bool {
            var page: NSView = self
            while !(page is PaneBox), let above = page.superview { page = above }
            return page.pointerLandsHere(event)
        }
    }
}
