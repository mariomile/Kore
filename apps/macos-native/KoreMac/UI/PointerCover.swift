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
    /// `.onHover` for the whole app. On macOS 27.3 SwiftUI's own hover never
    /// fired: the outline rail, a mention's Link, an agent's mark and the ×
    /// of a saved search stayed shut under the pointer. AppKit's tracking
    /// areas do fire.
    func onPointer(_ change: @escaping (Bool) -> Void) -> some View {
        background(PointerSense(change: change, move: nil))
    }

    /// `.onContinuousHover` for a page: where the pointer is, nil once it left.
    func onPointerMove(_ move: @escaping (CGPoint?) -> Void) -> some View {
        background(PointerSense(change: nil, move: move))
    }
}

/// What the window stacks, lowest first: only the one on top hears hover.
enum PointerLayer {
    case window, palette, settings, dialog

    /// The highest layer open now.
    @MainActor static var top: PointerLayer {
        guard let session = MacSession.current else { return .window }
        return session.dialog != nil ? .dialog : session.showsSettings ? .settings : session.showsQuickOpen ? .palette : .window
    }
}

extension EnvironmentValues {
    @Entry var pointerLayer = PointerLayer.window
}

private struct PointerSense: NSViewRepresentable {
    let change: ((Bool) -> Void)?
    let move: ((CGPoint?) -> Void)?
    @Environment(\.pointerLayer) private var layer

    func makeNSView(context: Context) -> Sensor { Sensor() }
    func updateNSView(_ view: Sensor, context: Context) {
        view.change = change
        view.move = move
        view.layerHere = layer
    }

    final class Sensor: NSView {
        var change: ((Bool) -> Void)?
        var move: ((CGPoint?) -> Void)?
        var layerHere = PointerLayer.window
        private var over = false {
            didSet {
                guard over != oldValue else { return }
                change?(over)
                if !over { move?(nil) }
            }
        }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            // One area for good: a new one at each layout lost the pointer resting on it.
            if trackingAreas.isEmpty {
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
            }
            // Scrolled away from under a pointer at rest, seen once the layout is done.
            if Self.probing, layerHere == .palette { print("[kore-mac] pointer areas \(trackingAreas.count) size \(bounds.size) visible \(visibleRect) hidden \(isHiddenOrHasHiddenAncestor)") }
            guard over else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.over, let window = self.window else { return }
                if !self.visibleRect.contains(self.convert(window.mouseLocationOutsideOfEventStream, from: nil)) { self.over = false }
            }
        }

        override func mouseEntered(with event: NSEvent) { probe("entered", event); follow(event) }
        override func mouseMoved(with event: NSEvent) { probe("moved", event); follow(event) }
        override func mouseExited(with event: NSEvent) { probe("exited", event); over = false }

        /// TEMPORARY: what the palette's rows hear on the runner.
        private static let probing = ProcessInfo.processInfo.arguments.contains("-KorePointerProbe")
        private func probe(_ what: String, _ event: NSEvent) {
            guard Self.probing else { return }
            let content = window?.contentView
            let point = content?.superview?.convert(event.locationInWindow, from: nil) ?? .zero
            let hit = content?.hitTest(point)
            print("[kore-mac] pointer \(what) size \(bounds.size) layer \(layerHere) top \(PointerLayer.top) lands \(lands(event)) at \(event.locationInWindow) hit \(hit.map { String(describing: type(of: $0)) } ?? "nil") window \(window.map { String(describing: type(of: $0)) } ?? "nil") parent \(window?.parent != nil)")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { over = false }
        }

        private func follow(_ event: NSEvent) {
            over = lands(event)
            if over { move?(convert(event.locationInWindow, from: nil)) }
        }

        /// The pointer is on this layer, not on a card laid over it. A
        /// popover or a panel is a window of its own, over all of them.
        private func lands(_ event: NSEvent) -> Bool {
            if let window, window.parent == nil, !(window is NSPanel), layerHere != PointerLayer.top { return false }
            var page: NSView = self
            while !(page is PaneBox), let above = page.superview { page = above }
            return page.pointerLandsHere(event)
        }
    }
}
