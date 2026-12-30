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
