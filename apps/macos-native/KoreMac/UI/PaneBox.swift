import AppKit
import SwiftUI

/// One pane's page: the page fills it; in a split it rests a step back while
/// another pane has the focus (Tauri's opacity-95).
final class PaneBox: NSView {
    /// How a page stands in the window.
    enum Shape {
        /// Alone, filling the page's card.
        case page
        /// In a split, on a card with a surface and corners of its own.
        case card
        /// In Flat's split: square, on the one surface under them all.
        case tile

        var radius: CGFloat { self == .card ? MacTokens.radiusXl : 0 }
    }

    let pane: MacPane.ID
    var shape = Shape.page {
        didSet { if shape != oldValue { needsDisplay = true } }
    }
    var dimmed = false {
        didSet { if dimmed != oldValue { alphaValue = dimmed ? 0.95 : 1 } }
    }
    /// Carried by a swipe (`SwipeStage`): the page draws its own surface,
    /// so the page under it never shows through, and casts its edge's shadow.
    var sliding = false {
        didSet { if sliding != oldValue { needsDisplay = true } }
    }

    /// A live page runs in here. WebKit holds the main thread, when a web view
    /// comes back to a window, until the page has drawn: out of sight it
    /// waits hidden in the window, for as long as the page is kept.
    var staysInWindow = false {
        didSet {
            guard !staysInWindow, isHidden else { return }
            removeFromSuperview()
            isHidden = false
        }
    }
    var isOutOfSight: Bool { superview == nil || isHidden }

    func leaveSight() {
        if staysInWindow { isHidden = true } else { removeFromSuperview() }
    }

    init(content: NSView, pane: MacPane.ID) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// What had the keys when they left: for another pane, or as the page went out of sight.
    private weak var keys: NSView?

    /// What has the keys now, when it is in here.
    private var holder: NSView? {
        (window?.firstResponder as? NSView).flatMap { $0.isDescendant(of: self) ? $0 : nil }
    }

    var hasKeys: Bool { holder != nil }

    /// Remembers what has the keys in here; false when nothing does.
    @discardableResult
    func keepKeys() -> Bool {
        guard let holder else { return false }
        keys = holder
        return true
    }

    /// The keys go back to what had them here; false when nothing did.
    @discardableResult
    func returnKeys() -> Bool {
        defer { keys = nil }
        guard let keys, keys.isDescendant(of: self) else { return false }
        window?.makeFirstResponder(keys)
        return true
    }

    /// The keys come in: back to what had them, else to the note's text; a
    /// page with neither takes them from the pane they were in.
    func takeKeys() {
        if !returnKeys() { window?.makeFirstResponder(MacSession.find(MacNoteTextView.self, in: self)) }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = shape == .card || sliding ? MacTokens.ns(.surface).cgColor : NSColor.clear.cgColor
        layer.cornerRadius = shape.radius
        layer.cornerCurve = .continuous
        // A split's panes clip to their place, so only a page filling the window casts a shadow.
        layer.masksToBounds = shape != .page
        let shadow = sliding && shape == .page
        layer.shadowColor = NSColor(MacTokens.scrim).cgColor
        layer.shadowOpacity = shadow ? 0.18 : 0
        layer.shadowRadius = shadow ? 12 : 0
        layer.shadowOffset = .zero
    }
}
