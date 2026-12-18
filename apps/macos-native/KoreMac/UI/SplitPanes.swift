import AppKit
import SwiftUI

// Split tabs on the Mac (Tauri #1035/#1037, apps/desktop/src/components/
// split-tab-view.tsx, pane-card.tsx, pane-corner-controls.tsx,
// pane-launcher.tsx): a tab's panes tiled free, an 8 pt gap between any two
// with no divider (drag it to resize, double-click it to even the panes out),
// each pane a card of its own with its split menu in the corner.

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
    /// Where a pane carried by its grip would land.
    private var landing: (pane: MacPane.ID, target: MacPane.ID, side: PaneTree.Side)?
    private lazy var preview: PanePreview = {
        let view = PanePreview()
        view.isHidden = true
        return view
    }()
    private var tree: PaneTree?
    private var boxes: [MacPane.ID: PaneBox] = [:]
    private var focus: MacPane.ID?
    /// The gap being dragged, where it started and the shares it started from.
    private var drag: (gap: PaneTree.Gap, start: CGFloat)?
    private var monitor: Any?
    /// The gap between two panes: the gutter you see and the handle you drag.
    static let gap = MacTokens.space2
    /// The least a drag leaves a pane, so none collapses to nothing.
    static let minimum: CGFloat = 240

    static func fits(_ tree: PaneTree, splitting target: UUID, side: PaneTree.Side, in bounds: CGRect) -> Bool {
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
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let tree else {
            for box in boxes.values { box.frame = bounds }
            return
        }
        let rects = tree.rects(in: bounds, gap: Self.gap)
        for (id, box) in boxes { box.frame = rects[id] ?? bounds }
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Focus

    /// A click anywhere in a pane focuses it, before the page handles it (a
    /// text view's own tracking loop would hide the click from a recognizer).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.focusPane(under: event)
            return event
        }
    }

    private func focusPane(under event: NSEvent) {
        guard tree != nil, event.window === window else { return }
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
        land((pane, target, side))
        boxes[pane]?.alphaValue = 0.5
    }

    /// The grip let go: the pane lands where the preview showed, or stays.
    func drop(_ pane: MacPane.ID) {
        if let landing, landing.pane == pane { onMove?(pane, landing.target, landing.side) }
        land(nil)
        boxes[pane]?.alphaValue = pane == focus ? 1 : 0.95
    }

    private func land(_ next: (pane: MacPane.ID, target: MacPane.ID, side: PaneTree.Side)?) {
        landing = next
        guard let next, let frame = boxes[next.target]?.frame else { preview.isHidden = true; return }
        var half = frame
        switch next.side {
        case .left: half.size.width /= 2
        case .right: half.size.width /= 2; half.origin.x += half.width
        case .top: half.size.height /= 2
        case .bottom: half.size.height /= 2; half.origin.y += half.height
        }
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

    private func gap(at point: NSPoint) -> PaneTree.Gap? {
        tree?.gaps(in: bounds, gap: Self.gap).first { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }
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
        if let sizes = tree?.sizes(of: gap.split), sizes != gap.sizes { onResize?(gap.split, sizes) }
    }
}

/// Where a carried pane would land: the target's half in the accent's soft tint.
private final class PanePreview: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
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
        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func cursorUpdate(with event: NSEvent) { (carrying ? NSCursor.closedHand : NSCursor.openHand).set() }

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

/// One pane's page in its card: the page fills it; in a split it draws the
/// card's surface and corners itself, and rests a step back while another
/// pane has the focus (Tauri's opacity-95).
final class PaneBox: NSView {
    let pane: MacPane.ID
    var carded = false {
        didSet { if carded != oldValue { needsDisplay = true } }
    }
    var dimmed = false {
        didSet { if dimmed != oldValue { alphaValue = dimmed ? 0.95 : 1 } }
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

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = carded ? MacTokens.ns(.surface).cgColor : NSColor.clear.cgColor
        layer.cornerRadius = carded ? MacTokens.radiusXl : 0
        layer.cornerCurve = .continuous
        layer.masksToBounds = carded
    }
}

/// Split controls live outside the scrolling page. The window owns the
/// single-pane split menu, so no page has to guess a trailing inset.
struct PaneRoot: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        VStack(spacing: 0) {
            if visibility.split {
                HStack(spacing: MacTokens.space2) {
                    Text(session.title(of: page.route))
                        .font(MacTokens.row)
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .horizontal) {
                        PaneCorner(pane: page.pane, split: true)
                        PaneCorner(pane: page.pane, split: true, compact: true)
                    }
                    .layoutPriority(1)
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.titleBar)
                Divider()
            }
            PageView(route: page.route)
                .environment(\.paneID, page.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
    }
}

/// Keep the same filters and actions accessible in a narrow pane.
struct AdaptiveToolbar<Content: View>: View {
    let title: String
    var dismissOnSearch = false
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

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
        .onChange(of: dismissOnSearch) { expanded = false }
    }
}

/// The split button and its menu, and the close button of a split's pane.
struct PaneCorner: View {
    let pane: MacPane.ID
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
                KoreIcon(name: compact ? "MoreHorizontal" : "SplitRight", size: 14)
                    .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovering = $0 }
            .iconHelp(compact ? "Pane options" : "Split")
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
    @State private var results: [NoteSummary] = []
    @State private var highlight = 0
    @FocusState private var focused: Bool

    private static let picks: [(label: String, icon: String, route: MacRoute)] = [
        ("Today", "Pencil", .today), ("Chat", "Chat", .chat), ("Notes", "Note", .allNotes),
        ("Tasks", "Checklist", .tasks), ("Graph", "Graph", .graph), ("Canvases", "Layers", .canvases),
    ]
    private static let shown = 6

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        // The picks sit high in a tall pane; in a short one the gap above gives way first.
        GeometryReader { proxy in
        ScrollView {
            VStack(spacing: MacTokens.space6) {
                field
                if trimmed.isEmpty { picks }
                if !results.isEmpty { list }
            }
            .frame(maxWidth: 448)
            .padding(.horizontal, MacTokens.space8)
            .padding(.top, max(MacTokens.space12, proxy.size.height * 0.18))
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear { focused = true }
        .task(id: trimmed) { await refresh() }
    }

    private var field: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            TextField("Open a note, a page or a chat…", text: $query)
                .textFieldStyle(.plain)
                .font(MacTokens.row)
                .focused($focused)
                .onSubmit { if let note = results.indices.contains(highlight) ? results[highlight] : results.first { open(note) } }
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .accessibilityLabel("Open in this pane")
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
            Text(trimmed.isEmpty ? "Recent" : "Notes")
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space3)
                .padding(.bottom, MacTokens.space1)
            ForEach(Array(results.enumerated()), id: \.element.path) { index, note in
                LauncherRow(note: note, highlighted: !trimmed.isEmpty && index == highlight) { open(note) }
                    .onHover { if $0 { highlight = index } }
            }
        }
    }

    private func step(_ by: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        highlight = max(0, min(results.count - 1, highlight + by))
        return .handled
    }

    private func refresh() async {
        let q = trimmed
        highlight = 0
        results = []
        if q.isEmpty {
            let recent = await Task.detached(priority: .userInitiated) { [notes = store.notes, opens = store.opens, limit = Self.shown] in
                var top: [(note: NoteSummary, date: Date)] = []
                for note in notes {
                    let date = opens[note.path] ?? note.modified
                    if top.count == limit, let last = top.last, date <= last.date { continue }
                    let index = top.firstIndex { $0.date < date } ?? top.count
                    top.insert((note, date), at: index)
                    if top.count > limit { top.removeLast() }
                }
                return top.map(\.note)
            }.value
            if !Task.isCancelled { results = recent }
        } else {
            let found = await store.lookup(q)
            if !Task.isCancelled { results = Array(found.prefix(Self.shown)) }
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
        .onHover { hovering = $0 }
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
        .onHover { hovering = $0 }
    }
}
