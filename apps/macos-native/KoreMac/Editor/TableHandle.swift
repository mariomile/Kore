import AppKit

/// One of the handles over the table under the pointer (TableHandles.swift).
final class TableHandle: NSView {
    enum Kind: String { case column, row, sort, addColumn, addRow, corner }

    /// A grip is as long as a finger of the pointer and as thin as a line of the table.
    static let grip = NSSize(width: 28, height: 12)
    static let mark: CGFloat = 20
    nonisolated static let bar: CGFloat = 12
    static let dot: CGFloat = 11
    /// The page's tone around the dot, which tells it from the lines it stands on.
    static let ring: CGFloat = 3

    let kind: Kind
    /// A press that stayed in its place.
    var onClick: (() -> Void)?
    /// A press that moves off it: follows the pointer until the button is up.
    var onPull: ((NSEvent) -> Void)?
    /// Which way its column is in order; nil: not by this one.
    var isAscending: Bool? { didSet { if isAscending != oldValue { needsDisplay = true } } }
    /// Its menu is open, or it is being pulled.
    var isHeld = false { didSet { if isHeld != oldValue { needsDisplay = true } } }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Named

    var label = "" { didSet { setAccessibilityLabel(label) } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { kind == .corner ? .handle : .button }
    override func accessibilityIdentifier() -> String { "table.\(kind.rawValue)" }
    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return onClick != nil
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = pointerLandsHere(event) }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func cursorUpdate(with event: NSEvent) {
        guard isHeld || pointerLandsHere(event) else { return }
        cursor.set()
    }

    private var cursor: NSCursor {
        switch kind {
        case .column, .row: isHeld ? .closedHand : .openHand
        case .corner: .frameResize(position: .bottomRight, directions: .all)
        case .sort, .addColumn, .addRow: .arrow
        }
    }

    override func mouseDown(with event: NSEvent) {
        isHeld = true
        cursor.set()
        defer { isHeld = false }
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                // Let go outside it, a press is called off.
                if bounds.insetBy(dx: -BlockGrip.clickRoom, dy: -BlockGrip.clickRoom).contains(convert(next.locationInWindow, from: nil)) { onClick?() }
                return
            }
            let moved = hypot(next.locationInWindow.x - event.locationInWindow.x, next.locationInWindow.y - event.locationInWindow.y)
            if let onPull, moved > BlockGrip.clickRoom {
                // Of a quick pull it may be the only step there is.
                window?.postEvent(next, atStart: true)
                return onPull(event)
            }
        }
    }

    // MARK: Drawn

    override func draw(_ dirtyRect: NSRect) {
        let isLit = isHovered || isHeld
        switch kind {
        case .column, .row:
            fill(capsule(bounds), isLit)
            let isAcross = kind == .column, dot: CGFloat = 2, gap: CGFloat = 4
            MacTokens.ns(isLit ? .textSecondary : .textMuted).setFill()
            for long in -1...1 {
                for short in [-0.5, 0.5] {
                    let along = CGFloat(long) * gap, over = CGFloat(short) * gap
                    let center = NSPoint(x: bounds.midX + (isAcross ? along : over), y: bounds.midY + (isAcross ? over : along))
                    NSBezierPath(ovalIn: NSRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)).fill()
                }
            }
        case .sort:
            fill(NSBezierPath(roundedRect: bounds, xRadius: MacTokens.radiusMd, yRadius: MacTokens.radiusMd), isLit)
            icon(isAscending.map { $0 ? "ArrowUp" : "ArrowDown" } ?? "SortVertical", 14, isAscending != nil ? .accent : isLit ? .textSecondary : .textMuted)
        case .addColumn, .addRow:
            fill(capsule(bounds), isLit)
            icon("Plus", 10, isLit ? .textSecondary : .textMuted)
        case .corner:
            let dot = NSRect(x: bounds.midX - Self.dot / 2, y: bounds.midY - Self.dot / 2, width: Self.dot, height: Self.dot)
            MacTokens.ns(.surface).setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: -Self.ring, dy: -Self.ring)).fill()
            MacTokens.ns(.accentFill).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    private func capsule(_ box: NSRect) -> NSBezierPath {
        let radius = min(box.width, box.height) / 2
        return NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
    }

    /// The hover step over the page's own tone, as the lines run under it.
    private func fill(_ shape: NSBezierPath, _ isLit: Bool) {
        MacTokens.ns(.surface).setFill()
        shape.fill()
        MacTokens.ns(isLit ? .surfaceActive : .surfaceHover).setFill()
        shape.fill()
    }

    private func icon(_ name: String, _ size: CGFloat, _ ink: MacTokens.Ink) {
        let box = NSRect(x: (bounds.midX - size / 2).rounded(), y: (bounds.midY - size / 2).rounded(), width: size, height: size)
        NSImage.kore(name, size: size, color: MacTokens.ns(ink))?.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// The size of the table beside the corner that is pulled: "3 × 5".
final class TableSizePill: NSView {
    private static var font: NSFont { MacTokens.tabular(MacTokens.inter(MacTokens.text2xs, .medium)) }
    private var words = NSAttributedString()

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(columns: Int, rows: Int, at corner: NSPoint) {
        words = NSAttributedString(string: "\(columns) × \(rows)", attributes: [.font: Self.font, .foregroundColor: MacTokens.ns(.textOnAccent)])
        let width = ceil(words.size().width) + 2 * MacTokens.space2, edge = superview.map { $0.visibleRect.maxX } ?? .infinity
        frame = NSRect(x: min(corner.x, edge - width - MacTokens.space1), y: corner.y, width: width, height: MacTokens.space5)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        MacTokens.ns(.accentFill).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let size = words.size()
        words.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}
