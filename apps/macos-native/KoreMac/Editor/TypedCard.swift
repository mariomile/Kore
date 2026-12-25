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

    /// Opens the card, or moves and resizes the open one, for the words typed
    /// in `view` from `offset` on: under them, or over them with no room below.
    func show(rows: Int, width: CGFloat, from offset: Int, in view: NSTextView, content: () -> some View) {
        guard let window = view.window else { return }
        let size = CGSize(width: width, height: CGFloat(min(rows, Self.maxRows)) * Self.rowHeight + 2 * Self.inset)
        let words = Self.words(at: offset, in: view, of: window), screen = window.screen?.visibleFrame ?? window.frame
        var origin = CGPoint(x: words.minX - MacTokens.space3, y: words.minY - MacTokens.space1 - size.height)
        if origin.y < max(screen.minY, window.frame.minY) + MacTokens.space2 { origin.y = words.maxY + MacTokens.space1 }
        origin.x = min(origin.x, screen.maxX - size.width - MacTokens.space2)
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
