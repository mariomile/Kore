import SwiftUI

/// A canvas (canvas-board.tsx): the board pans with the trackpad and zooms
/// with a pinch or ⌘-scroll (arrows, + − and 0 do it from the keyboard); groups behind, edges, then cards. A click
/// selects a card or an arrow: its menu colours it, shapes a text card and
/// deletes it, its corner resizes it and its side dots pull an arrow onto
/// another card. Drag a card to move it (a group takes the cards inside
/// it), double-click a note card to open the note, a text card or a group
/// to edit its text or name. Delete removes the selection, Esc lets go,
/// Edit > Undo takes the last edit back. Every edit is written once, on
/// release, into the file. Zoom and fit at the bottom right.
struct CanvasPage: View {
    let path: String
    /// The board's file, when it is not one of the vault's.
    var outside: OutsideFile? = nil
    /// A locked file is looked at, never changed.
    var editable = true
    /// Goes up when a file outside the vault changed on disk.
    var revision = 0
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var document: CanvasDocument?
    @State private var failed = false
    /// Where the board sits between gestures; `viewport` adds the pan under way.
    @State private var resting = CanvasViewport(zoom: 1, offset: .zero)
    /// The view a pinch started from.
    @State private var pinchFrom: CanvasViewport?
    @State private var fitted = false
    /// The rects a live move or resize gives nodes, drawn over the file's until release.
    @State private var live: [String: CGRect] = [:]
    /// The selected node or arrow.
    @State private var selected: String?
    /// The text card or group whose text is open.
    @State private var editing: String?
    /// An arrow being pulled out of a node's side, its loose end in pane points.
    @State private var pending: (from: String, side: CanvasDocument.Side, to: CGPoint)?
    @State private var pickingNote = false
    /// The file before and after each of this board's edits, newest last.
    @State private var history: [(before: Data, after: Data)] = []
    @State private var keys = CanvasKeyFocus()
    @GestureState private var pan: CGSize = .zero

    /// Where the board's file is read and saved.
    private var vault: Vault { outside?.home ?? store.vault }

    private var viewport: CanvasViewport {
        resting.moved(by: pan)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                MacTokens.surfaceApp
                    .contentShape(Rectangle())
                    .onTapGesture { select(nil) }
                if let document {
                    let drawn = drawn(document)
                    board(drawn)
                        .scaleEffect(viewport.zoom, anchor: .topLeading)
                        .offset(viewport.offset)
                    selection(drawn, in: document, pane: geo.size)
                } else if failed {
                    EmptyState(icon: "AlertTriangle", title: "Couldn’t read this canvas", detail: "The file is damaged or was made by another app. Kore didn’t change it.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // The board can be larger than the pane: keep the pane's size so its tools stay in view.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(.named(canvasPaneSpace))
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).updating($pan) { value, state, _ in state = value.translation }
                .onEnded { resting = resting.moved(by: $0.translation) })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { pinch in
                    let from = pinchFrom ?? resting
                    pinchFrom = from
                    resting = from.zoomed(by: pinch.magnification, about: pinch.startLocation)
                }
                .onEnded { _ in pinchFrom = nil })
            // Two fingers pan, ⌘ with the wheel zooms about the pointer (canvas-board.tsx onWheel).
            .background(ScrollWheel { delta, at, zooms in
                resting = zooms ? resting.zoomed(by: exp(delta.height * 0.01), about: at) : resting.moved(by: delta)
            })
            .overlay(alignment: .bottomTrailing) { zoomBox(geo.size).padding(MacTokens.space4) }
            .overlay(alignment: .bottomLeading) { if document != nil, editable { addBox(geo.size).padding(MacTokens.space4) } }
            .overlay(alignment: .topLeading) {
                // A file outside the vault has its name in the line over the board.
                if outside == nil {
                    PageTitle(CanvasDocument.displayName(path), count: CanvasLibrary.folderName(path), shortens: true)
                        .floatingWords(on: MacTokens.surfaceApp)
                        .frame(height: MacTokens.pageBar)
                        .padding(.leading, NotesTable.inset)
                        .padding(.trailing, PaneCorner.room(for: .canvas(path)))
                }
            }
            .background(CanvasKeys(focus: keys, remove: { if editing == nil { removeSelected() } }, escape: { select(nil) },
                                   pan: { resting = resting.moved(by: $0) }, zoom: { zoom(by: $0, in: geo.size) },
                                   fit: { fit(geo.size) }, undo: history.isEmpty ? nil : undo))
            .onAppear { fit(geo.size, readable: true) }
            .onChange(of: document) { if !fitted { fit(geo.size, readable: true) } }
        }
        .task(id: path) { load() }
        .onChange(of: store.revision) { load() }
        .onChange(of: revision) { load() }
    }

    private func zoomBox(_ size: CGSize) -> some View {
        HStack(spacing: 0) {
            Button { zoom(by: 1 / 1.2, in: size) } label: {
                Text("−").font(MacTokens.font(MacTokens.textBase)).foregroundStyle(MacTokens.textSecondary)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Zoom out")
            Text("\(Int((resting.zoom * 100).rounded()))%")
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textMuted)
                .monospacedDigit()
                .frame(width: 44)
            StripButton(icon: "Plus", help: "Zoom in") { zoom(by: 1.2, in: size) }
            StripButton(icon: "Locate", help: "Show everything") { fit(size) }
        }
        .floatingPill()
    }

    /// Add a note, a text card or a group (canvas-toolbar.tsx CanvasAddTools),
    /// centred on what the board shows.
    private func addBox(_ size: CGSize) -> some View {
        HStack(spacing: 2) {
            // A note's path in the vault means nothing in a file outside it.
            if outside == nil {
                CanvasTool(icon: "Note", title: "Note") { pickingNote = true }
                    .popover(isPresented: $pickingNote, arrowEdge: .top) {
                        NotePicker(prompt: "Add note…", hint: "Choose the note to put on the canvas") { note in
                            pickingNote = false
                            add(.file(note.path), size)
                        }
                    }
            }
            CanvasTool(icon: "Pencil", title: "Text") { add(.text, size) }
            CanvasTool(icon: "LayoutGrid", title: "Group") { add(.group, size) }
        }
        .floatingPill()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("canvas.add")
    }

    private func add(_ card: CanvasEdit.NewCard, _ size: CGSize) {
        guard let document else { return }
        let center = viewport.canvas(CGPoint(x: size.width / 2, y: size.height / 2))
        let id = CanvasEdit.newId()
        let rect = CanvasEdit.freeSpot(center: center, size: card.size, avoiding: document.nodes.filter { !$0.isGroup }.map(\.frame))
        write { CanvasEdit.add(&$0, id: id, rect: rect, card: card) }
        select(id)
        if case .file = card {} else { editing = id }
    }

    // MARK: Drawing

    /// The file's nodes with the rects a live drag gives them.
    private func drawn(_ document: CanvasDocument) -> CanvasDocument {
        guard !live.isEmpty else { return document }
        return CanvasDocument(nodes: document.nodes.map { node in
            guard let rect = live[node.id] else { return node }
            return CanvasDocument.Node(id: node.id, frame: rect, color: node.color, kind: node.kind, shape: node.shape)
        }, edges: document.edges)
    }

    @ViewBuilder private func board(_ document: CanvasDocument) -> some View {
        // Everything is laid out from the board's top-left corner (cards may sit at negative x, y).
        let origin = document.bounds?.origin ?? .zero
        let extent = canvasExtent(document, from: origin)
        let layouts = document.edgeLayouts
        ZStack(alignment: .topLeading) {
            ForEach(document.nodes.filter(\.isGroup)) { node in card(node, origin) }
            Canvas { context, _ in
                context.translateBy(x: -origin.x, y: -origin.y)
                for edge in layouts { draw(edge, in: &context) }
            }
            .frame(width: extent.width, height: extent.height)
            .allowsHitTesting(false)
            ForEach(layouts) { layout in
                // A click on (or near) the curve selects the arrow.
                Color.clear
                    .frame(width: extent.width, height: extent.height)
                    .contentShape(CanvasEdgeHit(layout: layout, origin: origin, width: 14 / resting.zoom))
                    .onTapGesture { select(layout.id) }
                    .accessibilityElement()
                    .accessibilityLabel(layout.edge.label.map { "Arrow \($0)" } ?? "Arrow")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("canvas.edge.\(layout.id)")
            }
            ForEach(document.nodes.filter { !$0.isGroup }) { node in card(node, origin) }
        }
        .offset(x: origin.x, y: origin.y)
    }

    private func draw(_ edge: CanvasDocument.EdgeLayout, in context: inout GraphicsContext) {
        var line = Path()
        line.move(to: edge.start)
        line.addCurve(to: edge.end, control1: edge.c1, control2: edge.c2)
        let ink = edge.id == selected ? MacTokens.accent : CanvasColors.color(edge.edge.color) ?? MacTokens.textMuted
        context.stroke(line, with: .color(ink), lineWidth: edge.id == selected ? 3 : 2)
        for (on, tip, side) in [(edge.edge.toArrow, edge.end, edge.toSide), (edge.edge.fromArrow, edge.start, edge.fromSide)] where on {
            var head = Path(); head.addLines(CanvasDocument.arrow(at: tip, side)); head.closeSubpath()
            context.fill(head, with: .color(ink))
        }
        if let label = edge.edge.label, !label.isEmpty {
            let text = context.resolve(Text(label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary))
            let size = text.measure(in: CGSize(width: 240, height: 40))
            let box = CGRect(x: edge.middle.x - size.width / 2 - 6, y: edge.middle.y - size.height / 2 - 3, width: size.width + 12, height: size.height + 6)
            context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(MacTokens.surfaceApp))
            context.draw(text, at: edge.middle)
        }
    }

    /// The edges' drawing surface: everything right and below the origin the board reaches.
    private func canvasExtent(_ document: CanvasDocument, from origin: CGPoint) -> CGSize {
        let maxX = document.nodes.map(\.frame.maxX).max() ?? 0
        let maxY = document.nodes.map(\.frame.maxY).max() ?? 0
        return CGSize(width: max(1, maxX - origin.x + 400), height: max(1, maxY - origin.y + 400))
    }

    private func card(_ node: CanvasDocument.Node, _ origin: CGPoint) -> some View {
        CanvasCardView(node: node, editing: editing == node.id, outside: outside, commit: { text in
            // Another card may be open by now: only this one closes.
            if editing == node.id { editing = nil }
            if let text { write { CanvasEdit.setText(&$0, id: node.id, text: text) } }
        }, resume: { keys.claim() })
        // A drag or a pan redraws only the cards it changes.
        .equatable()
        .frame(width: node.frame.width, height: node.frame.height)
        .offset(x: node.frame.minX - origin.x, y: node.frame.minY - origin.y)
        // Measured in the pane, not the card: dragging the board's outermost
        // card moves its origin, and the card's own space with it.
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(canvasPaneSpace))
            .onChanged { move(node.id, by: $0.translation) }
            .onEnded { _ in place() })
        .onTapGesture(count: 2) {
            switch node.kind {
            case .file(let file, _): open(file)
            case .text, .group: select(node.id); editing = node.id
            case .link(let url): if let link = URL(string: url) { NSWorkspace.shared.open(link) }
            }
        }
        .simultaneousGesture(TapGesture().onEnded { select(node.id) })
    }

    /// The selection's outline, handles and menu, or the arrow being pulled, over the board.
    @ViewBuilder private func selection(_ drawn: CanvasDocument, in file: CanvasDocument, pane: CGSize) -> some View {
        if let pending, let from = drawn.nodes.first(where: { $0.id == pending.from }) {
            CanvasPendingEdge(from: from.frame, side: pending.side, to: pending.to, viewport: viewport)
        }
        if let selected, let node = drawn.nodes.first(where: { $0.id == selected }) {
            CanvasNodeSelection(node: node, viewport: viewport, pane: pane,
                                resize: { resize(selected, by: $0) },
                                pull: { pending = (selected, $0, $1) },
                                drop: { connect(from: selected, side: $0, droppedAt: $1, in: file) },
                                actions: actions(for: selected))
        } else if let selected, let layout = drawn.edgeLayouts.first(where: { $0.id == selected }) {
            CanvasEdgeSelection(layout: layout, viewport: viewport, pane: pane, actions: actions(for: selected))
        }
    }

    private func open(_ file: String) {
        if let outside { return session.openLink(file, from: outside) }
        if CanvasDocument.isCanvas(file) { session.go(.canvas(file)) } else if file.lowercased().hasSuffix(".md") { session.go(.note(file)) } else {
            NSWorkspace.shared.open(store.vault.url(for: file))
        }
    }

    // MARK: Editing

    private func select(_ id: String?) {
        if editing != nil, editing != id { editing = nil }
        selected = id
        // Not while a card's text is open: its editor keeps the keys.
        if editing == nil { keys.claim() }
    }

    /// A card follows the drag, in pane points; a group takes the cards inside it. The travel
    /// snaps to the grid (not each card), so a group's cards keep their spacing.
    private func move(_ id: String, by translation: CGSize) {
        guard let document, let node = document.nodes.first(where: { $0.id == id }) else { return }
        if live.isEmpty { select(id); editing = nil }
        let dx = CanvasEdit.snap(translation.width / viewport.zoom), dy = CanvasEdit.snap(translation.height / viewport.zoom)
        let ids = [id] + (node.isGroup ? document.ids(inside: node) : [])
        live = Dictionary(document.nodes.filter { ids.contains($0.id) }.map { ($0.id, $0.frame.offsetBy(dx: dx, dy: dy)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// The corner handle's drag, in pane points; nil writes the new size.
    private func resize(_ id: String, by translation: CGSize?) {
        guard let translation else { place(); return }
        guard let frame = document?.nodes.first(where: { $0.id == id })?.frame else { return }
        let width = max(CanvasEdit.minSize, frame.width + CanvasEdit.snap(translation.width / viewport.zoom))
        let height = max(CanvasEdit.minSize, frame.height + CanvasEdit.snap(translation.height / viewport.zoom))
        live = [id: CGRect(origin: frame.origin, size: CGSize(width: width, height: height))]
    }

    /// Writes where a move or resize left the nodes.
    private func place() {
        let frames = Dictionary((document?.nodes ?? []).map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        let changed = live.filter { frames[$0.key] != $0.value }
        if !changed.isEmpty { write { CanvasEdit.place(&$0, changed) } }
        live = [:]
    }

    /// A connector dot let go over another node draws the arrow to the side
    /// of it nearest the pointer.
    private func connect(from id: String, side: CanvasDocument.Side, droppedAt point: CGPoint, in file: CanvasDocument) {
        pending = nil
        let dropped = viewport.canvas(point)
        guard let target = file.node(at: dropped), target.id != id else { return }
        let edge = CanvasEdit.newId()
        write { CanvasEdit.connect(&$0, id: edge, from: id, fromSide: side, to: target.id, toSide: CanvasDocument.nearestSide(target.frame, dropped)) }
        select(edge)
    }

    private func actions(for id: String) -> CanvasSelectionActions {
        CanvasSelectionActions(
            color: { color in write { CanvasEdit.color(&$0, id: id, color: color) } },
            shape: { shape in write { CanvasEdit.shape(&$0, id: id, shape: shape) } },
            remove: removeSelected)
    }

    private func removeSelected() {
        guard let id = selected else { return }
        select(nil)
        write { CanvasEdit.remove(&$0, ids: [id]) }
    }

    // MARK: Viewport

    /// The whole board in view. Opening a board (`readable`) never goes
    /// under 90%, where its cards stop being readable: a board wider than
    /// the pane opens at its top left, and the fit button shows it all.
    private func fit(_ size: CGSize, readable: Bool = false) {
        guard let bounds = document?.bounds, size.width > 0 else { return }
        fitted = true
        let margin: CGFloat = 48
        // The board starts under its name.
        let height = size.height - MacTokens.pageBar
        let padded = bounds.insetBy(dx: -margin, dy: -margin)
        let whole = min(1, max(0.1, min(size.width / padded.width, height / padded.height)))
        let zoom = readable ? max(whole, Self.readableZoom) : whole
        func place(_ room: CGFloat, _ length: CGFloat, _ start: CGFloat) -> CGFloat {
            room >= length * zoom ? (room - length * zoom) / 2 - start * zoom : margin - start * zoom
        }
        resting = CanvasViewport(zoom: zoom, offset: CGSize(width: place(size.width, bounds.width, bounds.minX),
                                                           height: MacTokens.pageBar + place(height, bounds.height, bounds.minY)))
    }
    static let readableZoom: CGFloat = 0.9

    private func zoom(by factor: CGFloat, in size: CGSize) {
        resting = resting.zoomed(by: factor, about: CGPoint(x: size.width / 2, y: size.height / 2))
    }

    // MARK: The file

    private func load() {
        let url = vault.url(for: path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { failed = true; return }
        if let parsed = try? CanvasDocument.parse(text) { if parsed != document { document = parsed } } else { failed = true }
    }

    /// Changes the file's JSON as it is on disk now: every key Kore doesn't
    /// touch, and a change made elsewhere meanwhile, is kept.
    private func write(_ change: (inout [String: Any]) -> Void) {
        guard editable else { session.notify("This canvas is read only"); return }
        do {
            var step: (before: Data, after: Data)?
            try changeFile { before in
                guard let after = try CanvasEdit.apply(change, to: before) else { return nil }
                step = (before, after)
                return after
            }
            guard let step else { return }
            history = Array((history + [step]).suffix(Self.undoDepth))
            load()
        } catch { saveFailed() }
    }
    static let undoDepth = 50

    /// A board of the vault may be rewritten meanwhile, as a note it names moves.
    private func changeFile(_ next: (Data) throws -> Data?) throws {
        guard outside == nil else { return try vault.changeFile(path, next) }
        try CanvasFollow.writing.withLock { try vault.changeFile(path, next) }
    }

    /// Puts the file back as it was before this board's last edit, unless
    /// someone else changed it since: that would throw their change away.
    private func undo() {
        guard let last = history.popLast() else { return }
        do {
            var undone = false
            try changeFile { now in
                undone = now == last.after
                return undone ? last.before : nil
            }
            guard undone else {
                history = []
                session.notify("This canvas changed elsewhere, so there’s nothing to undo")
                return
            }
            load()
            select(nil)
        } catch { saveFailed() }
    }

    private func saveFailed() { session.notify("Couldn’t save the canvas", failed: true) }
}

/// What the board can take, by name: a note, a text card, a group.
private struct CanvasTool: View {
    let icon: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textSecondary)
                Text(title).font(MacTokens.control).foregroundStyle(MacTokens.text)
            }
            .fixedSize()
            .padding(.horizontal, MacTokens.space3)
            .frame(height: MacTokens.space8)
            .background(Capsule().fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityLabel("Add \(title.lowercased())")
    }
}

/// An arrow's click target: its curve, widened to `width` either side.
private struct CanvasEdgeHit: Shape {
    let layout: CanvasDocument.EdgeLayout
    let origin: CGPoint
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        var curve = Path()
        curve.move(to: layout.start)
        curve.addCurve(to: layout.end, control1: layout.c1, control2: layout.c2)
        return curve
            .applying(CGAffineTransform(translationX: -origin.x, y: -origin.y))
            .strokedPath(StrokeStyle(lineWidth: width, lineCap: .round))
    }
}
