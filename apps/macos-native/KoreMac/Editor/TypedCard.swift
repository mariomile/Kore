import AppKit
import SwiftUI

/// The card that opens by the words being typed (`/`, `[[`, `#`, `@`): a
/// panel of rows over the window, which never takes the keyboard.
@MainActor
final class TypedCard {
    static let maxRows = 9, rowHeight: CGFloat = 32, inset: CGFloat = 6

    private var panel: NSPanel?
    var isOpen: Bool { panel != nil }

    nonisolated init() {}

    /// The card with `rows` rows.
    func show(rows: Int, width: CGFloat, from offset: Int, in view: NSTextView, content: () -> some View) {
        show(height: Self.height(min(rows, Self.maxRows)), width: width, from: offset, in: view, content: content)
    }

    /// Opens the card, or moves and resizes the open one, for the words typed
    /// in `view` from `offset` on: under them, or over them with no room below,
    /// and no taller than the room there.
    func show(height: CGFloat, width: CGFloat, from offset: Int, in view: NSTextView, content: () -> some View) {
        guard let window = view.window else { return }
        let words = Self.words(at: offset, in: view, of: window), screen = window.screen?.visibleFrame ?? window.frame
        let below = words.minY - MacTokens.space1 - max(screen.minY, window.frame.minY) - MacTokens.space2
        let above = screen.maxY - MacTokens.space2 - words.maxY - MacTokens.space1
        let isUnder = below >= height || below >= above
        // Taller than its side has room for, AppKit would push it back over the words.
        let fitting = Int((max(below, above) - 2 * Self.inset) / Self.rowHeight)
        let size = CGSize(width: width, height: min(height, Self.height(max(1, fitting))))
        let sides = Self.room(in: window).insetBy(dx: MacTokens.space2, dy: 0)
        let origin = CGPoint(x: max(sides.minX, min(words.minX - MacTokens.space3, sides.maxX - size.width)),
                             y: isUnder ? words.minY - MacTokens.space1 - size.height : words.maxY + MacTokens.space1)
        let frame = CGRect(origin: origin, size: size)
        if let panel {
            panel.setFrame(frame, display: true)
            return
        }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        let host = NSHostingView(rootView: content())
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        self.panel = panel
    }

    /// Whether a card so wide stays inside what shows of `window`.
    static func fits(width: CGFloat, in window: NSWindow?) -> Bool {
        guard let window else { return false }
        return width + 2 * MacTokens.space2 <= room(in: window).width
    }

    /// The part of `window` on its screen: all of it unless it goes off the edge.
    private static func room(in window: NSWindow) -> CGRect {
        let shown = (window.screen?.visibleFrame ?? window.frame).intersection(window.frame)
        return shown.isNull ? window.frame : shown
    }

    private static func height(_ rows: Int) -> CGFloat { CGFloat(rows) * rowHeight + 2 * inset }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Where the words at `offset` stand on screen. A key has just changed
    /// their line, and TextKit gives it its place for good only as the page is
    /// laid out: read before that, it stands higher than its words are drawn.
    private static func words(at offset: Int, in view: NSTextView, of window: NSWindow) -> NSRect {
        let start = NSRange(location: offset, length: 0)
        if let note = view as? MacNoteTextView {
            note.textLayoutManager?.textViewportLayoutController.layoutViewport()
            if let rect = note.glyphRect(for: start) { return window.convertToScreen(note.convert(rect, to: nil)) }
        }
        return view.firstRect(forCharacterRange: start, actualRange: nil)
    }
}
