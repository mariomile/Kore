import SwiftUI

/// A canvas (canvas-board.tsx): the board pans with the trackpad and zooms
/// with a pinch or ⌘-scroll; groups behind, edges, then cards. A click
/// selects a card or an arrow: its menu colours it, shapes a text card and
/// deletes it, its corner resizes it and its side dots pull an arrow onto
/// another card. Drag a card to move it (a group takes the cards inside
/// it), double-click a note card to open the note, a text card or a group
/// to edit its text or name. Delete removes the selection, Esc lets go,
/// Edit > Undo takes the last edit back. Every edit is written once, on
/// release, into the file. Zoom and fit at the bottom right.
struct CanvasPage: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var document: CanvasDocument?
    @State private var failed = false
    @State private var offset: CGSize = .zero
    @State private var zoom: CGFloat = 1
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
    /// The file before each of this board's edits, newest last.
    @State private var history: [Data] = []
    @State private var keys = CanvasKeyFocus()
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero

    private var viewport: CanvasViewport {
        CanvasViewport(zoom: zoom * pinch, offset: CGSize(width: offset.width + pan.width, height: offset.height + pan.height))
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
                    selection(drawn, in: document)
                } else if failed {
                    EmptyState(icon: "AlertTriangle", title: "Can't read this canvas", detail: "The file isn't JSON Canvas.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // The board can be larger than the pane: keep the pane's size so its tools stay in view.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(.named(canvasPaneSpace))
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).updating($pan) { value, state, _ in state = value.translation }
                .onEnded { value in offset.width += value.translation.width; offset.height += value.translation.height })
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom(by: value.magnification, around: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)) })
            .overlay(alignment: .bottomTrailing) { zoomBox(geo.size).padding(MacTokens.space3) }
            .overlay(alignment: .bottomLeading) { if document != nil { addBox(geo.size).padding(MacTokens.space3) } }
            .background(CanvasKeys(focus: keys, remove: removeSelected, escape: { select(nil) }, undo: history.isEmpty ? nil : undo))
            .onAppear { fit(geo.size, readable: true) }
            .onChange(of: document) { if !fitted { fit(geo.size, readable: true) } }
        }
        .task(id: path) { load() }
        .onChange(of: store.revision) { load() }
    }

    private func zoomBox(_ size: CGSize) -> some View {
        HStack(spacing: 0) {
            Button { zoom(by: 1 / 1.2, around: CGPoint(x: size.width / 2, y: size.height / 2)) } label: {
                Text("−").font(MacTokens.font(MacTokens.textBase)).foregroundStyle(MacTokens.textSecondary)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Zoom out")
            Text("\(Int((zoom * 100).rounded()))%")
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textMuted)
                .monospacedDigit()
                .frame(width: 44)
            StripButton(icon: "Plus", help: "Zoom in") { zoom(by: 1.2, around: CGPoint(x: size.width / 2, y: size.height / 2)) }
            StripButton(icon: "Locate", help: "Fit canvas") { fitted = false; fit(size) }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1))
    }

    /// Add a note, a text card or a group (canvas-toolbar.tsx CanvasAddTools),
    /// centred on what the board shows.
    private func addBox(_ size: CGSize) -> some View {
        HStack(spacing: 0) {
            StripButton(icon: "NotePlus", help: "Add note") { pickingNote = true }
                .popover(isPresented: $pickingNote, arrowEdge: .top) {
                    CanvasNotePicker { note in
                        pickingNote = false
                        add(.file(note.path), size)
                    }
                }
            StripButton(icon: "NoteEdit", help: "Add text card") { add(.text, size) }
            StripButton(icon: "LayoutGrid", help: "Add group") { add(.group, size) }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1))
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
                    .contentShape(CanvasEdgeHit(layout: layout, origin: origin, width: 14 / max(zoom, 0.1)))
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
        CanvasCardView(node: node, editing: editing == node.id) { text in
            editing = nil
            // The keys come back to the board, so Delete and Undo work on after typing.
            if selected != nil { keys.claim() }
            if let text { write { CanvasEdit.setText(&$0, id: node.id, text: text) } }
        }
        .frame(width: node.frame.width, height: node.frame.height)
        .offset(x: node.frame.minX - origin.x, y: node.frame.minY - origin.y)
        .gesture(DragGesture(minimumDistance: 3)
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
    @ViewBuilder private func selection(_ drawn: CanvasDocument, in file: CanvasDocument) -> some View {
        if let pending, let from = drawn.nodes.first(where: { $0.id == pending.from }) {
            CanvasPendingEdge(from: from.frame, side: pending.side, to: pending.to, viewport: viewport)
        }
        if let selected, let node = drawn.nodes.first(where: { $0.id == selected }) {
            CanvasNodeSelection(node: node, viewport: viewport,
                                resize: { resize(selected, by: $0) },
                                connect: { connect(from: selected, side: $0, to: $1, ended: $2, in: file) },
                                actions: actions(for: selected))
        } else if let selected, let layout = drawn.edgeLayouts.first(where: { $0.id == selected }) {
            CanvasEdgeSelection(layout: layout, viewport: viewport, actions: actions(for: selected))
        }
    }

    private func open(_ file: String) {
        if CanvasDocument.isCanvas(file) { session.go(.canvas(file)) } else if file.lowercased().hasSuffix(".md") { session.go(.note(file)) } else {
            NSWorkspace.shared.open(store.vault.url(for: file))
        }
    }

    // MARK: Editing

    private func select(_ id: String?) {
        if editing != nil, editing != id { editing = nil }
        selected = id
        // Not while a card's text is open: its editor keeps the keys.
        if id != nil, editing == nil { keys.claim() }
    }

    /// A card follows the drag; a group takes the cards inside it. The travel
    /// snaps to the grid (not each card), so a group's cards keep their spacing.
    private func move(_ id: String, by translation: CGSize) {
        guard let document, let node = document.nodes.first(where: { $0.id == id }) else { return }
        if live.isEmpty { select(id); editing = nil }
        let dx = CanvasEdit.snap(translation.width), dy = CanvasEdit.snap(translation.height)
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

    /// Follows a connector dot's drag; on release over another node, draws
    /// the arrow to the side of it nearest the pointer.
    private func connect(from id: String, side: CanvasDocument.Side, to point: CGPoint, ended: Bool, in file: CanvasDocument) {
        guard ended else { pending = (id, side, point); return }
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
        let padded = bounds.insetBy(dx: -margin, dy: -margin)
        let whole = min(1, max(0.1, min(size.width / padded.width, size.height / padded.height)))
        zoom = readable ? max(whole, Self.readableZoom) : whole
        func place(_ room: CGFloat, _ length: CGFloat, _ start: CGFloat) -> CGFloat {
            room >= length * zoom ? (room - length * zoom) / 2 - start * zoom : margin - start * zoom
        }
        offset = CGSize(width: place(size.width, bounds.width, bounds.minX),
                        height: place(size.height, bounds.height, bounds.minY))
    }
    static let readableZoom: CGFloat = 0.9

    private func zoom(by factor: CGFloat, around center: CGPoint) {
        let next = min(2.5, max(0.1, zoom * factor))
        let scale = next / zoom
        offset = CGSize(width: center.x - (center.x - offset.width) * scale, height: center.y - (center.y - offset.height) * scale)
        zoom = next
    }

    // MARK: The file

    private func load() {
        let url = store.vault.url(for: path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { failed = true; return }
        if let parsed = try? CanvasDocument.parse(text) { if parsed != document { document = parsed } } else { failed = true }
    }

    /// Changes the file's JSON in place: every key Kore doesn't touch is
    /// kept. The file as it was goes on the undo history.
    private func write(_ change: (inout [String: Any]) -> Void) {
        let url = store.vault.url(for: path)
        guard let data = try? Data(contentsOf: url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        change(&root)
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]),
              out != data, (try? out.write(to: url, options: .atomic)) != nil else { return }
        history = Array((history + [data]).suffix(Self.undoDepth))
        Vault.wrote(url)
        load()
    }
    static let undoDepth = 50

    /// Puts the file back as it was before this board's last edit.
    private func undo() {
        guard let previous = history.popLast() else { return }
        let url = store.vault.url(for: path)
        guard (try? previous.write(to: url, options: .atomic)) != nil else { return }
        select(nil)
        editing = nil
        Vault.wrote(url)
        load()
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

/// "Add note": find the note to put on the canvas.
private struct CanvasNotePicker: View {
    let pick: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let notes = q.isEmpty
            ? Array(store.notes.sorted { $0.modified > $1.modified }.prefix(8))
            : Array(store.notes.filter { $0.matches(q) }.prefix(8))
        VStack(alignment: .leading, spacing: 2) {
            Text("Choose the note to put on the canvas")
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space1)
            FilterField(text: $query, placeholder: "Add note…", width: 248)
                .padding(.bottom, MacTokens.space1)
                .accessibilityIdentifier("canvas.notePicker")
            ForEach(notes) { note in
                PickRow(title: note.displayTitle, trailing: note.folder.isEmpty ? nil : note.folder) { pick(note) }
                    .padding(.horizontal, MacTokens.space1)
            }
            if notes.isEmpty {
                Text("No notes found").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).padding(MacTokens.space2)
            }
        }
        .padding(MacTokens.space3)
        .frame(width: 272)
    }
}

