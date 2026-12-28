import AppKit
import SwiftUI

extension NSView {
    /// Whether the pointer of `event` lands on this view (or a view inside
    /// it) and not on something laid over it in the window, such as a Kore
    /// dialog or the Settings card. AppKit hands a view its hover and cursor
    /// events by tracking area, whatever covers it, so every AppKit view that
    /// shows a hover or sets a cursor asks this first: otherwise rows lit up
    /// and the I-beam showed through the type editor (Mario 2026-12-20).
    func pointerLandsHere(_ event: NSEvent) -> Bool { pointerHit(event) != nil }

    /// The view the pointer lands on, when it is this one or one inside it.
    func pointerHit(_ event: NSEvent) -> NSView? { hit(at: event.locationInWindow) }

    /// The same for a `place` in the window.
    func hit(at place: NSPoint) -> NSView? {
        guard let content = window?.contentView else { return self }
        let point = content.superview?.convert(place, from: nil) ?? place
        guard let hit = content.hitTest(point), hit === self || hit.isDescendant(of: self) else { return nil }
        return hit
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

/// Where the pointer stood when the keys took over. What comes under a pointer
/// at rest, as a card opens or closes or a list changes, was not pointed at:
/// only a pointer that moved since then lights a row or chooses one.
struct PointerRest: Equatable {
    private let place: NSPoint

    init(at place: NSPoint = NSEvent.mouseLocation) { self.place = place }

    func moved(to now: NSPoint = NSEvent.mouseLocation) -> Bool { now != place }
}

/// The lit row of a list the keys walk and Return picks from: the pointer takes
/// it over only by moving, never by resting where a row comes to lie.
struct LitRow: Equatable {
    private(set) var index = 0
    private var rest = PointerRest()

    /// A key lit `index`.
    mutating func light(_ index: Int, pointer: NSPoint = NSEvent.mouseLocation) {
        self.index = index
        rest = PointerRest(at: pointer)
    }

    /// The pointer is on `index`: the row to light now, nil when none changes.
    func pointed(at index: Int, pointer: NSPoint = NSEvent.mouseLocation) -> LitRow? {
        guard index != self.index, rest.moved(to: pointer) else { return nil }
        var row = self
        row.index = index
        return row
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
            guard over, !LiveScroll.shared.holds(self) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.over, let window = self.window else { return }
                if !self.holds(self.convert(window.mouseLocationOutsideOfEventStream, from: nil)) { self.over = false }
            }
        }

        override func mouseEntered(with event: NSEvent) { follow(event) }
        override func mouseMoved(with event: NSEvent) { follow(event) }
        override func mouseExited(with event: NSEvent) {
            guard !LiveScroll.shared.holds(self) else { return }
            guard over, rests else { over = false; return }
            // Read once more when the layout behind this exit is done.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.over else { return }
                self.over = self.rests
            }
        }

        /// Still under the pointer: a layout can take the area away and send an
        /// exit while the pointer rests on it, which shut a row's × as it was reached.
        private var rests: Bool {
            guard NSApp.isActive, let window, holds(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return false }
            return NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        }

        /// Inside this view's own edges and on screen. AppKit counts a view as
        /// visible past its edges, so a row's area is as large as its list and
        /// every row there hears the pointer on one of them.
        func holds(_ point: NSPoint) -> Bool { bounds.contains(point) && visibleRect.contains(point) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { over = false }
        }

        private func follow(_ event: NSEvent) {
            guard !LiveScroll.shared.holds(self) else { return }
            let point = convert(event.locationInWindow, from: nil)
            over = holds(point) && lands(at: event.locationInWindow)
            if over { move?(point) }
        }

        /// The page under it came to rest.
        func lookAgain() {
            guard let window else { return }
            over = rests && lands(at: window.mouseLocationOutsideOfEventStream)
        }

        /// The pointer is on this page, not on a card laid over the window.
        private func lands(at place: NSPoint) -> Bool {
            var page: NSView = self
            while !(page is PaneBox), let above = page.superview { page = above }
            return page.hit(at: place) != nil
        }
    }
}
