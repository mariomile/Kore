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
        background(PointerSense(change: change, move: nil))
    }

    /// `.onContinuousHover` for a page: where the pointer is, nil once it left.
    func onPointerMove(_ move: @escaping (CGPoint?) -> Void) -> some View {
        background(PointerSense(change: nil, move: move))
    }
}

struct PointerSense: NSViewRepresentable {
    let change: ((Bool) -> Void)?
    let move: ((CGPoint?) -> Void)?

    func makeNSView(context: Context) -> Sensor { Sensor() }
    func updateNSView(_ view: Sensor, context: Context) {
        view.change = change
        view.move = move
    }

    final class Sensor: NSView {
        var change: ((Bool) -> Void)?
        var move: ((CGPoint?) -> Void)?
        private var over = false {
            didSet {
                guard over != oldValue else { return }
                change?(over)
                if !over { move?(nil) }
            }
        }

        /// Without it a view is visible past its own edges, and every row's
        /// area was the whole list: all of them heard the pointer on one.
        override var clipsToBounds: Bool { get { true } set {} }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        /// Nor does it stand between VoiceOver and the buttons of its row.
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            // One area for good: a new one at each layout lost the pointer resting on it.
            if trackingAreas.isEmpty {
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
            }
            // Scrolled away from under a pointer at rest, seen once the layout is done.
            guard over else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.over, let window = self.window else { return }
                if !self.visibleRect.contains(self.convert(window.mouseLocationOutsideOfEventStream, from: nil)) { self.over = false }
            }
        }

        override func mouseEntered(with event: NSEvent) { follow(event) }
        override func mouseMoved(with event: NSEvent) { follow(event) }
        override func mouseExited(with event: NSEvent) {
            print("[kore-mac] pointer exit at \(convert(event.locationInWindow, from: nil)) now \(window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero) in \(visibleRect) over \(over) rests \(rests)")
            over = over && rests
        }

        /// Still under the pointer: a layout can take the area away and send an
        /// exit while the pointer rests on it, which shut a row's × as it was reached.
        private var rests: Bool {
            guard NSApp.isActive, let window,
                  NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
            else { return false }
            return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { over = false }
        }

        private func follow(_ event: NSEvent) {
            over = lands(event)
            if over { move?(convert(event.locationInWindow, from: nil)) }
        }

        /// The pointer is on this page, not on a card laid over the window.
        private func lands(_ event: NSEvent) -> Bool {
            var page: NSView = self
            while !(page is PaneBox), let above = page.superview { page = above }
            return page.pointerLandsHere(event)
        }
    }
}
