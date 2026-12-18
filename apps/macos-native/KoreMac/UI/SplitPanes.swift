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
    /// How far a page's own top-right chrome steps left so the pane's corner
    /// buttons never cover it (Tauri's --pane-corner-clear).
    @Entry var paneCornerClear: CGFloat = 0
}

/// The front tab's page cards: one filling the card as before, or a split's
/// panes laid out by its tree, each in its own `PaneBox`.
final class PaneArea: PageCard {
    var onResize: ((UUID, [CGFloat]) -> Void)?
    var onEqualize: (() -> Void)?
    var onFocus: ((MacPane.ID) -> Void)?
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

/// A pane's page with its corner controls: the split menu on every pane, a
/// close button in a split, left of the rail's opener on the pane beside it.
struct PaneRoot: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    private static let button: CGFloat = 28
    private static let spacing: CGFloat = 2

    var body: some View {
        // The opener itself is drawn by the window (MainWindow's RailToggle),
        // in this corner, so it glides with the card.
        let opener = session.tabsInSidebar && !session.railShown && visibility.corner
        let count = CGFloat(1 + (visibility.split ? 1 : 0) + (opener ? 1 : 0))
        PageView(route: page.route)
            .environment(\.paneID, page.pane)
            .environment(\.paneCornerClear, count * Self.button + (count - 1) * Self.spacing + MacTokens.space2)
            .overlay(alignment: .topTrailing) {
                PaneCorner(pane: page.pane, split: visibility.split)
                    .padding(.top, 14)
                    .padding(.trailing, 12 + (opener ? Self.button + Self.spacing : 0))
            }
    }
}

/// The split button and its menu, and the close button of a split's pane.
private struct PaneCorner: View {
    let pane: MacPane.ID
    let split: Bool
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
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
                KoreIcon(name: "SplitRight", size: 14)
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
            .iconHelp("Split")
            if split {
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
        .onAppear { focused = true; refresh() }
        .onChange(of: query) { highlight = 0; refresh() }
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MacTokens.space2), count: 3), spacing: MacTokens.space2) {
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

    private func refresh() {
        let q = trimmed
        guard !q.isEmpty else {
            results = Array(store.notes.sorted { (store.opens[$0.path] ?? $0.modified) > (store.opens[$1.path] ?? $1.modified) }.prefix(Self.shown))
            return
        }
        Task {
            let found = await store.lookup(q)
            guard trimmed == q else { return }
            results = Array(found.prefix(Self.shown))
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
