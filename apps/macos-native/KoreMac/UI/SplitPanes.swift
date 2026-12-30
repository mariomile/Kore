import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Split tabs on the Mac (Tauri #1035/#1037, apps/desktop/src/components/
// split-tab-view.tsx, pane-card.tsx, pane-corner-controls.tsx,
// pane-launcher.tsx): a tab's panes tiled free, an 8 pt gap between any two
// (drag it to resize, double-click it to even the panes out), each pane a card
// of its own with its split menu in the corner. Flat has no cards: its panes
// lie on the one page, and a hairline runs down each gap.

extension EnvironmentValues {
    /// The pane a page is in, for what it opens into itself (the launcher).
    @Entry var paneID: MacPane.ID?
}

extension UTType {
    /// A tab being dragged (Info.plist exports it). Its own type, so a note's
    /// text view or a board lane that takes plain text never takes a tab.
    static let koreTab = UTType(exportedAs: "app.kore.native.tab")
}

/// What a dragged tab pill or sidebar tab row carries: which tab it is.
struct TabDrag: Transferable {
    let tab: MacTab.ID

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .koreTab) { Data($0.tab.uuidString.utf8) } importing: { data in
            guard let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { throw CocoaError(.coderReadCorrupt) }
            return TabDrag(tab: id)
        }
    }
}

/// Where a dragged tab lands on a pane: its middle shows the page there, an
/// edge opens it beside (Tauri's PaneDropZone).
enum PaneZone: Equatable {
    case middle
    case side(PaneTree.Side)
}

/// The front tab's page cards: one filling the card as before, or a split's
/// panes laid out by its tree, each in its own `PaneBox`.
final class PaneArea: PageCard {
    var onResize: ((UUID, [CGFloat]) -> Void)?
    var onEqualize: (() -> Void)?
    var onFocus: ((MacPane.ID) -> Void)?
    var onMove: ((MacPane.ID, MacPane.ID, PaneTree.Side) -> Void)?
    /// Use the full tree even when only a zoomed pane is visible.
    var dropTree: (() -> PaneTree)?
    var onDropTab: ((MacTab.ID, UUID, PaneZone) -> Void)?
    /// Where what is carried would land: a pane (or the split's root, for its
    /// whole edge) and the zone of it. `pane` is the pane a grip carries.
    private var landing: (pane: MacPane.ID?, target: UUID, zone: PaneZone)?
    private lazy var preview: PanePreview = {
        let view = PanePreview()
        view.isHidden = true
        return view
    }()
    private var tree: PaneTree?
    private var boxes: [MacPane.ID: PaneBox] = [:]
    /// Flat's line in each of the tree's gaps, in the same order.
    private var lines: [PaneLine] = []
    private var focus: MacPane.ID?
    /// The pane a key just moved to, until `place` has it on screen.
    private var keysDue: MacPane.ID?
    /// The gap being dragged, where it started and the shares it started from.
    private var drag: (gap: PaneTree.Gap, start: CGFloat)?
    private var monitor: Any?
    /// The gap between two panes: the gutter you see and the handle you drag.
    static let gap = MacTokens.space2
    /// The least a drag leaves a pane, so none collapses to nothing.
    static let minimum: CGFloat = 240

    static func fits(_ tree: PaneTree, splitting target: UUID, side: PaneTree.Side, in bounds: CGRect) -> Bool {
        guard tree.id == target || tree.leaves.contains(target) else { return false }
        let candidate = tree.splitting(target, side: side, with: UUID())
        return candidate.rects(in: bounds, gap: gap).values.allSatisfy {
            $0.width >= minimum && $0.height >= minimum
        }
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func place(_ boxes: [MacPane.ID: PaneBox], tree: PaneTree?, focus: MacPane.ID) {
        self.boxes = boxes
        self.focus = focus
        if drag == nil { self.tree = tree }
        tiled = tree != nil
        needsLayout = true
        if let due = keysDue, due == focus, let box = boxes[due], box.window != nil {
            keysDue = nil
            box.takeKeys()
        }
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layLines()
        guard let tree else {
            for box in boxes.values { box.frame = bounds }
            return
        }
        let rects = tree.rects(in: bounds, gap: Self.gap)
        for (id, box) in boxes { box.frame = rects[id] ?? bounds }
        window?.invalidateCursorRects(for: self)
    }

    private func layLines() {
        let gaps = look == .flat ? tree?.gaps(in: bounds, gap: Self.gap) ?? [] : []
        let lit = lines.contains(where: \.lit)
        while lines.count > gaps.count { lines.removeLast().removeFromSuperview() }
        while lines.count < gaps.count {
            let line = PaneLine { [weak self] in self?.lightLine(under: $0) }
            lines.append(line)
            addSubview(line, positioned: .below, relativeTo: nil)
        }
        for (line, gap) in zip(lines, gaps) {
            line.lay(gap.line(in: bounds), reach: Self.reach(gap))
        }
        // The lit one may have gone, or moved away from a pointer at rest.
        if let window, lit || drag != nil { lightLine(under: window.mouseLocationOutsideOfEventStream) }
    }

    /// The line a press at `point` (in the window) would take is a step
    /// stronger, one at most where two meet; so is the one being dragged,
    /// wherever the pointer has gone. None in a window that isn't the key one.
    private func lightLine(under point: NSPoint?) {
        let point = window?.isKeyWindow == true ? point : nil
        let held = drag?.gap ?? point.flatMap { gap(at: convert($0, from: nil)) }
        for (line, gap) in zip(lines, tree?.gaps(in: bounds, gap: Self.gap) ?? []) {
            line.lit = gap.split == held?.split && gap.index == held?.index
        }
    }

    // MARK: Focus

    /// A click anywhere in a pane focuses it, before the page handles it (a
    /// text view's own tracking loop would hide the click from a recognizer).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard window != nil else { return }
        registerForDraggedTypes([Self.tabType])
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.focusPane(under: event)
            return event
        }
    }

    /// `pane` was reached from the keyboard: typing goes on in it, not in the
    /// one left. It takes the keys once laid out as the focused one.
    func giveKeys(to pane: MacPane.ID) {
        for box in boxes.values where box.pane != pane { box.keepKeys() }
        keysDue = pane
    }

    /// The page whose keys something over the pages holds.
    private weak var held: PaneBox?
    var arrival = PageArrival()

    /// Settings, a dialog or the palette came over the pages (`covered`), or
    /// went away: no key reaches a note under one, and the note has them again
    /// after. A field in what goes away still has them now, as it leaves the
    /// window only once faded out, so the note takes them from it.
    func holdKeys(_ covered: Bool) {
        arrival.covered = covered
        defer { settleArrival() }
        if covered {
            guard let box = focusedBox, box.keepKeys() else { return }
            held = box
            window?.makeFirstResponder(nil)
        } else if let box = held {
            held = nil
            if box === focusedBox { box.returnKeys() }
        }
    }

    /// The pane with the focus, on screen.
    var focusedBox: PaneBox? { focus.flatMap { boxes[$0] } }

    private func focusPane(under event: NSEvent) {
        // Not a click on what lies over the panes: one in the palette's field
        // sent the picked note to the pane under it.
        guard tree != nil, event.window === window, pointerLandsHere(event) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let id = boxes.first(where: { $0.value.frame.contains(point) })?.key, id != focus else { return }
        focus = id
        onFocus?(id)
    }

    // MARK: Moving a pane

    /// The grip carried `pane` to a point in the window: the half of the
    /// pane under it nearest the pointer lights up as where it would land.
    func carry(_ pane: MacPane.ID, to point: NSPoint) {
        let local = convert(point, from: nil)
        guard tree != nil, let hit = boxes.first(where: { $0.key != pane && $0.value.frame.contains(local) }) else {
            land(nil); return
        }
        let target = hit.key, frame = hit.value.frame
        let edges: [(PaneTree.Side, CGFloat)] = [
            (.left, (local.x - frame.minX) / frame.width), (.right, (frame.maxX - local.x) / frame.width),
            (.top, (local.y - frame.minY) / frame.height), (.bottom, (frame.maxY - local.y) / frame.height),
        ]
        let side = edges.min { $0.1 < $1.1 }!.0
        land((pane, target, .side(side)))
        boxes[pane]?.alphaValue = 0.5
    }

    /// The grip let go: the pane lands where the preview showed, or stays.
    func drop(_ pane: MacPane.ID) {
        if let landing, landing.pane == pane, case .side(let side) = landing.zone { onMove?(pane, landing.target, side) }
        land(nil)
        boxes[pane]?.alphaValue = pane == focus ? 1 : 0.95
    }

    // MARK: Dropping a tab

    static let tabType = NSPasteboard.PasteboardType(UTType.koreTab.identifier)
    /// A split's outer rim, where a page lands along its whole edge (a chat
    /// under two notes). Thinner than any pane's band, so it wins there.
    private static let rim: CGFloat = 20

    /// Where a tab dragged to `point` (in this view) would land, Tauri's
    /// rule: a split's rim first; then a pane's edge, its outer quarter,
    /// the nearer outer edge winning a corner; else the pane's middle.
    func zone(at point: NSPoint) -> (target: UUID, zone: PaneZone)? {
        func nearest(_ frame: NSRect, within band: (NSRect) -> CGSize) -> PaneTree.Side? {
            let reach = band(frame)
            let edges: [(side: PaneTree.Side, distance: CGFloat, reach: CGFloat)] = [
                (.left, point.x - frame.minX, reach.width), (.right, frame.maxX - point.x, reach.width),
                (.top, point.y - frame.minY, reach.height), (.bottom, frame.maxY - point.y, reach.height),
            ]
            var best: (side: PaneTree.Side, distance: CGFloat)?
            for edge in edges where edge.distance >= 0 && edge.distance < edge.reach {
                if best == nil || edge.distance < best!.distance { best = (edge.side, edge.distance) }
            }
            return best?.side
        }
        guard bounds.contains(point) else { return nil }
        if let tree, let side = nearest(bounds, within: { _ in CGSize(width: Self.rim, height: Self.rim) }) {
            return (tree.id, .side(side))
        }
        guard let hit = boxes.first(where: { $0.value.frame.contains(point) }) else { return nil }
        if let side = nearest(hit.value.frame, within: { CGSize(width: $0.width / 4, height: $0.height / 4) }) {
            return (hit.key, .side(side))
        }
        return (hit.key, .middle)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { aim(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { aim(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { land(nil) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { land(nil) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { land(nil) }
        guard let landing, landing.pane == nil, let data = sender.draggingPasteboard.data(forType: Self.tabType),
              let tab = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return false }
        guard accepts(landing.target, landing.zone) else { return false }
        onDropTab?(tab, landing.target, landing.zone)
        return true
    }

    private func aim(_ sender: any NSDraggingInfo) -> NSDragOperation {
        hover(at: convert(sender.draggingLocation, from: nil)) ? .move : []
    }

    /// A tab held over `point` (in this view): the preview shows where it
    /// would land. False where it would land nowhere.
    @discardableResult
    func hover(at point: NSPoint) -> Bool {
        guard let hit = zone(at: point), accepts(hit.target, hit.zone) else { land(nil); return false }
        land((nil, hit.target, hit.zone))
        return true
    }

    private func accepts(_ target: UUID, _ zone: PaneZone) -> Bool {
        guard case .side(let side) = zone else { return boxes[target] != nil }
        return Self.fits(dropTree?() ?? tree ?? .pane(target), splitting: target, side: side, in: bounds)
    }

    private func land(_ next: (pane: MacPane.ID?, target: UUID, zone: PaneZone)?) {
        landing = next
        guard let next, let frame = next.target == tree?.id ? bounds : boxes[next.target]?.frame else {
            preview.isHidden = true; return
        }
        var half = frame
        switch next.zone {
        case .middle: break
        case .side(.left): half.size.width /= 2
        case .side(.right): half.size.width /= 2; half.origin.x += half.width
        case .side(.top): half.size.height /= 2
        case .side(.bottom): half.size.height /= 2; half.origin.y += half.height
        }
        // A carried pane needs no words; a dropped tab is told where it goes.
        preview.label = next.pane == nil ? PanePreview.label(for: next.zone) : nil
        if preview.superview !== self { addSubview(preview) }
        if subviews.last !== preview { addSubview(preview, positioned: .above, relativeTo: nil) }
        let appearing = preview.isHidden
        preview.isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = appearing || MacTokens.reduceMotion ? 0 : 0.12
            context.allowsImplicitAnimation = true
            preview.frame = half
        }
    }

    // MARK: Resizing

    /// Where the pointer has hold of a gap: 2 pt more on each side.
    private static func reach(_ gap: PaneTree.Gap) -> CGRect { gap.rect.insetBy(dx: -2, dy: -2) }

    private func gap(at point: NSPoint) -> PaneTree.Gap? {
        tree?.gaps(in: bounds, gap: Self.gap).first { Self.reach($0).contains(point) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, gap(at: convert(point, from: superview)) != nil else { return super.hitTest(point) }
        return self
    }

    override func resetCursorRects() {
        guard let tree else { return }
        for gap in tree.gaps(in: bounds, gap: Self.gap) {
            addCursorRect(gap.rect, cursor: gap.axis == .row ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let gap = gap(at: point) else { return super.mouseDown(with: event) }
        if event.clickCount == 2 { onEqualize?(); return }
        drag = (gap, gap.axis == .row ? point.x : point.y)
        needsLayout = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let tree else { return super.mouseDragged(with: event) }
        let gap = drag.gap
        let point = convert(event.locationInWindow, from: nil)
        let length = max(1, gap.length)
        let moved = ((gap.axis == .row ? point.x : point.y) - drag.start) / length
        let i = gap.index
        let pair = gap.sizes[i] + gap.sizes[i + 1]
        let least = min(Self.minimum / length, pair / 2)
        var sizes = gap.sizes
        sizes[i] = max(least, min(pair - least, gap.sizes[i] + moved))
        sizes[i + 1] = pair - sizes[i]
        self.tree = tree.resizing(gap.split, to: sizes)
        needsLayout = true
    }

    /// Drawn live while dragged, written once on release.
    override func mouseUp(with event: NSEvent) {
        guard let gap = drag?.gap else { return super.mouseUp(with: event) }
        drag = nil
        needsLayout = true
        if let sizes = tree?.sizes(of: gap.split), sizes != gap.sizes { onResize?(gap.split, sizes) }
    }
}

/// Where a carried pane or tab would land: the target's half in the
/// accent's soft tint, a dropped tab's with a pill saying where it goes.
private final class PanePreview: NSView {
    private let pill = NSHostingView(rootView: DropPill(text: "", icon: "SplitRight"))
    var label: (text: String, icon: String)? {
        didSet {
            if let label { pill.rootView = DropPill(text: label.text, icon: label.icon) }
            pill.isHidden = label == nil
            needsLayout = true
        }
    }

    static func label(for zone: PaneZone) -> (text: String, icon: String) {
        switch zone {
        case .middle: ("Open here", "SplitRight")
        case .side(.left): ("Open on the left", "SplitRight")
        case .side(.right): ("Open on the right", "SplitRight")
        case .side(.top): ("Open above", "SplitDown")
        case .side(.bottom): ("Open below", "SplitDown")
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.sizingOptions = []
        pill.isHidden = true
        addSubview(pill)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let size = pill.fittingSize
        pill.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                            width: size.width, height: size.height).integral
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = MacTokens.ns(.accentSoft).cgColor
        layer.borderColor = MacTokens.ns(.accent).withAlphaComponent(0.55).cgColor
        layer.borderWidth = 2
        layer.cornerRadius = MacTokens.radiusXl
        layer.cornerCurve = .continuous
    }
}

/// The accent pill in a drop preview: where the page will open.
private struct DropPill: View {
    let text: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            KoreIcon(name: icon, size: 14)
            Text(text).font(MacTokens.font(MacTokens.textXs, .medium))
        }
        .foregroundStyle(MacTokens.textOnAccent)
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 28)
        .background(Capsule().fill(MacTokens.accentFill))
        .fixedSize()
    }
}

/// The six-dot grip in a split pane's corner: drag it onto another pane to
/// move this one there (Mario 2026-12-18, "Maniglia nell'angolo").
private struct PaneGrip: NSViewRepresentable {
    let pane: MacPane.ID

    func makeNSView(context: Context) -> GripView { GripView(pane: pane) }
    func updateNSView(_ view: GripView, context: Context) {}

    final class GripView: NSView {
        let pane: MacPane.ID
        private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
        private var carrying = false { didSet { if carrying != oldValue { needsDisplay = true } } }
        private var pressed: NSPoint?

        init(pane: MacPane.ID) {
            self.pane = pane
            super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("Move this pane")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 28) }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hovering = pointerLandsHere(event) }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func cursorUpdate(with event: NSEvent) {
            guard carrying || pointerLandsHere(event) else { return }
            (carrying ? NSCursor.closedHand : NSCursor.openHand).set()
        }

        private var area: PaneArea? {
            sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? PaneArea }.first
        }

        override func draw(_ dirtyRect: NSRect) {
            if hovering || carrying {
                MacTokens.ns(.surfaceHover).setFill()
                NSBezierPath(ovalIn: bounds).fill()
            }
            MacTokens.ns(hovering || carrying ? .text : .textMuted).setFill()
            let dot: CGFloat = 2.5, gap: CGFloat = 5
            for column in 0..<2 {
                for row in 0..<3 {
                    let x = bounds.midX + (CGFloat(column) - 0.5) * gap - dot / 2
                    let y = bounds.midY + CGFloat(row - 1) * gap - dot / 2
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: dot, height: dot)).fill()
                }
            }
        }

        override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed else { return }
            let point = event.locationInWindow
            // Past 5 pt a press is a carry (as the block grip).
            if !carrying, hypot(point.x - pressed.x, point.y - pressed.y) < 5 { return }
            if !carrying { carrying = true; NSCursor.closedHand.set() }
            area?.carry(pane, to: point)
        }

        override func mouseUp(with event: NSEvent) {
            pressed = nil
            guard carrying else { return }
            carrying = false
            area?.drop(pane)
            NSCursor.openHand.set()
        }
    }
}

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

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, !isHidden, let scrolling = LiveScroll.shared.target(in: self, at: superview.convert(point, to: nil)) else { return super.hitTest(point) }
        return scrolling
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

/// Split controls live outside the scrolling page. The window owns the
/// single-pane split menu, so no page has to guess a trailing inset.
struct PaneRoot: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    /// The page's own words for its title, when it is about one note.
    @State private var about: AboutNote?

    var body: some View {
        VStack(spacing: 0) {
            // A file outside the vault has a line of its own, with the corner in it.
            if visibility.split, !page.route.isOutside {
                HStack(spacing: MacTokens.space2) {
                    PaneTitle(route: page.place(in: session), about: about)
                    SplitPaneCorner(pane: page.pane, route: page.route)
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.titleBar)
                // No line under it: space and tone part it from the page.
            }
            PageView(route: page.route)
                .environment(\.paneID, page.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) { PageCorner(page: page) }
                .onPreferenceChange(AboutNote.Key.self) { about = $0 }
        }
    }
}

/// A split pane's corner, shorter where the pane is narrow.
struct SplitPaneCorner: View {
    let pane: MacPane.ID
    let route: MacRoute

    var body: some View {
        ViewThatFits(in: .horizontal) {
            PaneCorner(pane: pane, route: route, split: true)
            PaneCorner(pane: pane, route: route, split: true, compact: true)
        }
        .layoutPriority(1)
    }
}

/// A split pane's title, in the page's own words when it is about one note.
/// On Flat, with no card to stand out, only the pane with the focus wears its
/// title in full ink.
private struct PaneTitle: View {
    let route: MacRoute
    let about: AboutNote?
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @AppStorage(MacLook.key) private var look = MacLook.standard

    var body: some View {
        let flat = look == .flat
        if let about {
            AboutNoteTitle(about: about, ink: flat && !visibility.focused ? MacTokens.textSecondary : MacTokens.text)
        } else {
            Text(session.title(of: route))
                .font(MacTokens.row)
                .foregroundStyle(flat && visibility.focused ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The page's top right corner: Find's bar while it is open on this page's
/// note, else a lone pane's split and •••, which sit in the card and not in
/// the window's band above it (Mario 2026-12-19: "devono stare dentro...
/// sfruttiamo meglio lo spazio sopra").
private struct PageCorner: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        if session.noteFind?.session?.page === visibility {
            NoteFindCorner()
        } else if !visibility.split {
            PaneCorner(pane: page.pane, route: page.route, split: false)
                .frame(height: PaneCorner.bar(of: page.route))
                .padding(.trailing, PaneCorner.inset)
        }
    }
}

/// Keep the same filters and actions accessible in a narrow pane.
struct AdaptiveToolbar<Content: View>: View {
    let title: String
    var dismissOnSearch = false
    /// The page's top line, beside a lone pane's split and ••• buttons
    /// (they sit in the card's corner): it ends where they begin.
    var besideCorner = true
    @ViewBuilder let content: () -> Content
    @State private var expanded = false
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content()
            HStack(spacing: MacTokens.space2) {
                Text(title).font(MacTokens.headline).lineLimit(1)
                Spacer(minLength: 0)
                StripButton(icon: "MoreHorizontal", help: "\(title) options") { expanded.toggle() }
                    .popover(isPresented: $expanded) {
                        content().fixedSize().padding(MacTokens.space3)
                    }
            }
        }
        .padding(.trailing, besideCorner && !visibility.split ? PaneCorner.room - MacTokens.space5 : 0)
        .onChange(of: dismissOnSearch) { expanded = false }
    }
}

/// The split button and its menu, and the close button of a split's pane.
struct PaneCorner: View {
    /// From the card's right edge, and the room a page leaves beside it on
    /// its top line (the daily's date pill stands to its left).
    static let inset = MacTokens.space3
    static let room = room(for: .today)
    /// The room beside the corner on a page of `route`: its split button,
    /// its ••• when it has one, and the gap a page's own controls keep.
    static func room(for route: MacRoute) -> CGFloat {
        let buttons: CGFloat = PageMenuButton.shows(route) ? 2 : 1
        return buttons * 28 + (buttons - 1) * 2 + inset + MacTokens.space2
    }
    /// The height of the top line these buttons share with the page's own:
    /// a page with a title and tools there is taller than a note's.
    static func bar(of route: MacRoute) -> CGFloat {
        switch route {
        case .allNotes, .folder, .tag, .tasks, .activity, .insights, .browser, .file, .outside, .graph, .graphPart, .localGraph, .memory, .canvases, .canvas, .livePages, .trash, .base("", _): MacTokens.pageBar
        default: MacTokens.titleBar
        }
    }
    let pane: MacPane.ID
    let route: MacRoute
    let split: Bool
    var compact = false
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            if split && !compact {
                PaneGrip(pane: pane)
                    .frame(width: 28, height: 28)
                    .help("Drag to move this pane")
            }
            Menu {
                Button("Split Right") { session.split(.right, from: pane) }
                Button("Split Down") { session.split(.bottom, from: pane) }
                if split {
                    let zoomed = session.tabs[session.active].zoomed
                    Divider()
                    Button(zoomed == pane ? "Show All Panes" : "Zoom This Pane") { session.toggleZoom(pane) }
                    Button("Swap with the Pane Beside") { session.swapPane(pane) }
                        .disabled(zoomed != nil)
                    Button("Move to Its Own Tab") { session.movePaneToTab(pane) }
                    Divider()
                    Button("Close Pane") { session.closePane(pane) }
                }
            } label: {
                KoreIcon(name: "SplitRight", size: 14, spoken: compact ? "Pane options" : "Split")
                    .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onPointer { hovering = $0 }
            .iconHelp(compact ? "Pane options" : "Split")
            if PageMenuButton.shows(route) {
                PageMenuButton(route: route, pane: pane)
            }
            if split && !compact {
                StripButton(icon: "Close", size: 14, muted: true, help: "Close pane  ⌘W") { session.closePane(pane) }
            }
        }
    }
}

/// What a new pane shows (Tauri's PaneLauncher, Mario 2026-12-17: "un
/// lanciatore"): a search over the vault, the main pages a click away, and
/// the notes opened last. What is picked opens in this pane.
struct PaneLauncher: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.paneID) private var pane
    @State private var query = ""
    @State private var results = FoundNotes()
    @State private var highlight = LitRow()
    /// The split is drawn: its two panes in place, this one still empty.
    @State private var opened = false

    /// Also the kinds the tab strip's + offers (NewTabPicker).
    static let picks: [(label: String, icon: String, route: MacRoute)] = [
        ("Today", "Pencil", .today), ("Chat", "Chat", .chat), ("Notes", "Note", .allNotes),
        ("Tasks", "Checklist", .tasks), ("Graph", "Graph", .graph), ("Canvases", "Layers", .canvases),
    ]
    private static let shown = 6

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    /// The rows are the ones for the words typed: only then does a key pick one.
    private var answered: Bool { results.words == trimmed }

    var body: some View {
        // The turn that opens a split also wraps the page beside it anew: the
        // pane shows first, what it offers the turn after.
        if opened {
            launcher
        } else {
            Color.clear.onAppear { ActionSignpost.nextTurn { opened = true } }
        }
    }

    private var launcher: some View {
        // The picks sit high in a tall pane; in a short one the gap above gives way first.
        GeometryReader { proxy in
        PageScroll {
            VStack(spacing: MacTokens.space6) {
                field
                if trimmed.isEmpty { picks }
                if !results.notes.isEmpty { list }
            }
            .panelWidth(upTo: 448)
            .padding(.horizontal, MacTokens.space8)
            .padding(.top, max(MacTokens.space12, proxy.size.height * 0.18))
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .task(id: trimmed) { await refresh() }
    }

    private var field: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            // It comes in a turn after its pane, where `@FocusState` is dropped.
            KeyField(text: $query, placeholder: "Open a note, a page or a chat…", size: MacTokens.textXs, weight: .regular,
                     accessibilityLabel: "Open in this pane",
                     submit: { if answered, let note = results.notes.indices.contains(highlight.index) ? results.notes[highlight.index] : results.notes.first { open(note) } },
                     keys: { step($0 == .down ? 1 : -1) })
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 40)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private var picks: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: MacTokens.space2)], spacing: MacTokens.space2) {
            ForEach(Self.picks, id: \.label) { pick in
                LauncherPick(label: pick.label, icon: pick.icon) { go(pick.route) }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(results.words.isEmpty ? "Recent" : "Notes")
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space3)
                .padding(.bottom, MacTokens.space1)
            ForEach(Array(results.notes.enumerated()), id: \.element.path) { index, note in
                LauncherRow(note: note, highlighted: answered && !trimmed.isEmpty && index == highlight.index) { open(note) }
                    .onPointerMove { if $0 != nil, let row = highlight.pointed(at: index) { highlight = row } }
            }
        }
    }

    private func step(_ by: Int) {
        guard answered, !results.notes.isEmpty else { return }
        highlight.light(max(0, min(results.notes.count - 1, highlight.index + by)))
    }

    private func refresh() async {
        let q = trimmed
        highlight.light(0)
        if q.isEmpty {
            let recent = await Task.detached(priority: .userInitiated) { [notes = store.notes, opens = store.opens, limit = Self.shown] in
                RecentNotes.top(notes, opens: opens, limit: limit)
            }.value
            if !Task.isCancelled { results = FoundNotes(notes: recent) }
        } else {
            Perf.shared.begin("search_results")
            await store.lookup(q) { found in
                // A second answer (notes were being read) keeps the row picked meanwhile.
                let picked = answered && highlight.index > 0 && results.notes.indices.contains(highlight.index) ? results.notes[highlight.index].path : nil
                results = FoundNotes(words: q, notes: Array(found.prefix(Self.shown)))
                highlight.light(picked.flatMap { path in results.notes.firstIndex { $0.path == path } } ?? 0)
                ActionSignpost.afterCommit { Perf.shared.end("search_results") }
            }
        }
    }

    private func open(_ note: NoteSummary) {
        if let day = MacSession.dayFormatter.date(from: note.title) { go(.day(day)) } else { go(.note(note.path)) }
    }

    private func go(_ route: MacRoute) {
        if let pane { session.go(route, in: pane) } else { session.go(route) }
    }
}

private struct LauncherPick: View {
    let label: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 16)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(MacTokens.surfaceHover))
                Text(label).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

private struct LauncherRow: View {
    let note: NoteSummary
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    private var daily: Bool { MacSession.dayFormatter.date(from: note.title) != nil }
    /// Where the note lives, quietly, after its title.
    private var folder: String {
        (note.path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " / ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                KoreIcon(name: daily ? "Calendar" : "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                Text(daily ? DayHeader.label(MacSession.dayFormatter.date(from: note.title) ?? .now) : note.displayTitle)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(folder)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(highlighted || hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
