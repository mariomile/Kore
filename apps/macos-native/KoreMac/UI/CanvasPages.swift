import SwiftUI

// MARK: Canvases

/// Every board in the vault (canvas/canvas-index.tsx): New canvas first, then
/// a card per `.canvas` file drawn as its shapes shrunk, newest first; boards
/// under an `archive` folder wait in a collapsed Archived section.
struct CanvasesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var entries: [CanvasLibrary.Entry] = []
    @State private var showsArchived = false

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: MacTokens.space4, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                Text("Canvases")
                    .font(MacTokens.headline)
                    .foregroundStyle(MacTokens.text)
                    .frame(height: 28)
                LazyVGrid(columns: columns, alignment: .leading, spacing: MacTokens.space4) {
                    NewCanvasCard(action: create)
                    ForEach(entries.filter { !$0.archived }) { CanvasTile(entry: $0) }
                }
                let archived = entries.filter(\.archived)
                if !archived.isEmpty {
                    Button { withAnimation(MacTokens.snappy) { showsArchived.toggle() } } label: {
                        HStack(spacing: MacTokens.space2) {
                            KoreIcon(name: showsArchived ? "ChevronDown" : "ChevronRight", size: 14)
                            Text("Archived").font(MacTokens.row)
                            Text("\(archived.count)").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                        }
                        .foregroundStyle(MacTokens.textSecondary)
                    }
                    .buttonStyle(.korePlain)
                    .padding(.top, MacTokens.space4)
                    if showsArchived {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: MacTokens.space4) {
                            ForEach(archived) { CanvasTile(entry: $0) }
                        }
                    }
                }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, MacTokens.space6)
            .padding(.vertical, MacTokens.space5)
        }
        .task(id: store.revision) {
            let vault = store.vault
            entries = await Task.detached { CanvasLibrary.entries(vault.files()) }.value
        }
    }

    private func create() {
        if let path = Self.create(in: store) { session.go(.canvas(path)) }
    }

    /// A blank board, `Untitled canvas.canvas` (then 2, 3…) at the vault's
    /// root; its path, or nil when the write fails.
    static func create(in store: VaultStore) -> String? {
        let fm = FileManager.default
        var name = "Untitled canvas", n = 1
        while fm.fileExists(atPath: store.vault.url(for: name + ".canvas").path) { n += 1; name = "Untitled canvas \(n)" }
        let path = name + ".canvas"
        guard (try? Data(#"{"nodes":[],"edges":[]}"#.utf8).write(to: store.vault.url(for: path), options: .atomic)) != nil else { return nil }
        Vault.wrote(store.vault.url(for: path))
        return path
    }
}

private struct NewCanvasCard: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        KoreIcon(name: "Plus", size: 20)
                            .foregroundStyle(MacTokens.textOnAccent)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(MacTokens.accentFill))
                            .scaleEffect(hovering ? 1.05 : 1)
                    }
                    .padding(6)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New canvas").font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Text("Blank board").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, MacTokens.space3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityLabel("New canvas")
        .accessibilityIdentifier("canvas.new")
        .onHover { hovering = $0 }
        .animation(MacTokens.snappy, value: hovering)
    }
}

/// One board: its shapes shrunk, its name, its folder and age.
private struct CanvasTile: View {
    let entry: CanvasLibrary.Entry
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var thumbnail: CanvasLibrary.Thumbnail?
    @State private var loaded = false
    @State private var hovering = false

    var body: some View {
        Button { session.go(.canvas(entry.path)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(MacTokens.surfaceHover)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            CanvasThumbnail(thumbnail: thumbnail).padding(MacTokens.space3)
                        } else if loaded {
                            Text("Empty").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .padding(6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CanvasDocument.displayName(entry.path))
                        .font(MacTokens.row)
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "Folder", size: 12)
                        Text(CanvasLibrary.folderName(entry.path)).lineLimit(1)
                        Spacer(minLength: MacTokens.space2)
                        Text(RelativeDay.recency(entry.modified)).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                    }
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, MacTokens.space3)
            }
            .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(hovering ? MacTokens.surfaceHover.opacity(0.5) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .task(id: entry.modified) {
            let url = store.vault.url(for: entry.path)
            thumbnail = await Task.detached {
                (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? CanvasDocument.parse($0) }.flatMap(CanvasLibrary.thumbnail)
            }.value
            loaded = true
        }
    }
}

/// A board's shapes fitted into the card: groups as outlines, cards as tinted blocks, edges as lines.
private struct CanvasThumbnail: View {
    let thumbnail: CanvasLibrary.Thumbnail

    var body: some View {
        Canvas { context, size in
            let box = thumbnail.viewBox
            let scale = min(size.width / box.width, size.height / box.height)
            let dx = (size.width - box.width * scale) / 2 - box.minX * scale
            let dy = (size.height - box.height * scale) / 2 - box.minY * scale
            func map(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale + dx, y: r.minY * scale + dy, width: r.width * scale, height: r.height * scale) }
            func map(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + dx, y: p.y * scale + dy) }
            for edge in thumbnail.edges {
                var path = Path()
                path.move(to: map(edge.start))
                path.addCurve(to: map(edge.end), control1: map(edge.c1), control2: map(edge.c2))
                context.stroke(path, with: .color(MacTokens.textMuted.opacity(0.6)), lineWidth: 1)
            }
            for node in thumbnail.nodes {
                let rect = map(node.frame)
                let shape = Path(roundedRect: rect, cornerRadius: max(1.5, 8 * scale))
                let tint = CanvasColors.color(node.color)
                if node.isGroup {
                    context.stroke(shape, with: .color(tint ?? MacTokens.textMuted.opacity(0.5)), lineWidth: 1)
                } else {
                    context.fill(shape, with: .color(tint.map { $0.opacity(0.25) } ?? MacTokens.surface))
                    context.stroke(shape, with: .color(tint ?? MacTokens.border), lineWidth: 1)
                }
            }
        }
    }
}

/// JSON Canvas colours (canvas-colors.ts): presets 1–6, or a hex.
enum CanvasColors {
    static let presets: [String: UInt32] = ["1": 0xEF4444, "2": 0xF97316, "3": 0xEAB308, "4": 0x22C55E, "5": 0x06B6D4, "6": 0xA855F7]

    static func color(_ value: String?) -> Color? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        var hex: UInt32
        if let preset = presets[value] {
            hex = preset
        } else {
            guard value.hasPrefix("#"), let parsed = UInt32(value.dropFirst().prefix(6), radix: 16), value.count >= 7 else { return nil }
            hex = parsed
        }
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: One board

/// A canvas (canvas-board.tsx): the board pans with the trackpad and zooms
/// with a pinch or ⌘-scroll; groups behind, edges, then cards. Drag a card
/// to move it (written back into the file), double-click a note card to
/// open the note, a text card to edit it. Zoom and fit at the bottom right.
struct CanvasPage: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @State private var document: CanvasDocument?
    @State private var failed = false
    @State private var offset: CGSize = .zero
    @State private var zoom: CGFloat = 1
    @State private var fitted = false
    @State private var dragging: (id: String, delta: CGSize)?
    @State private var editing: String?
    @State private var pickingNote = false
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                MacTokens.surfaceApp
                if let document {
                    board(document)
                        .scaleEffect(zoom * pinch, anchor: .topLeading)
                        .offset(x: offset.width + pan.width, y: offset.height + pan.height)
                } else if failed {
                    EmptyState(icon: "AlertTriangle", title: "Can't read this canvas", detail: "The file isn't JSON Canvas.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // The board can be larger than the pane: keep the pane's size so its tools stay in view.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).updating($pan) { value, state, _ in state = value.translation }
                .onEnded { value in offset.width += value.translation.width; offset.height += value.translation.height })
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom(by: value.magnification, around: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)) })
            .overlay(alignment: .bottomTrailing) { zoomBox(geo.size).padding(MacTokens.space3) }
            .overlay(alignment: .bottomLeading) { if document != nil { addBox(geo.size).padding(MacTokens.space3) } }
            .onAppear { fit(geo.size, readable: true) }
            .onChange(of: document?.bounds?.origin) { old, new in
                // A card added left of or above the board moves its origin: keep the view still.
                guard fitted, let old, let new, old != new else { return }
                offset.width += (new.x - old.x) * zoom
                offset.height += (new.y - old.y) * zoom
            }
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
            StripButton(icon: "Locate", help: "Fit the board") { fitted = false; fit(size) }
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
        let origin = document.bounds?.origin ?? .zero
        let center = CGPoint(x: (size.width / 2 - offset.width) / zoom + origin.x,
                             y: (size.height / 2 - offset.height) / zoom + origin.y)
        let id = CanvasEdit.newNodeId()
        let rect = CanvasEdit.freeSpot(center: center, size: card.size, avoiding: document.nodes.filter { !$0.isGroup }.map(\.frame))
        write { CanvasEdit.add(&$0, id: id, rect: rect, card: card) }
        if case .text = card { editing = id }
    }

    @ViewBuilder private func board(_ document: CanvasDocument) -> some View {
        let frames = Dictionary(document.nodes.map { node in (node.id, moved(node)) }, uniquingKeysWith: { a, _ in a })
        let shifted = CanvasDocument(nodes: document.nodes.map { node in
            CanvasDocument.Node(id: node.id, frame: frames[node.id] ?? node.frame, color: node.color, kind: node.kind)
        }, edges: document.edges)
        // Everything is laid out from the board's top-left corner (cards may sit at negative x, y).
        let origin = document.bounds?.origin ?? .zero
        let extent = canvasExtent(shifted, from: origin)
        ZStack(alignment: .topLeading) {
            ForEach(shifted.nodes.filter(\.isGroup)) { node in card(node, origin) }
            Canvas { context, _ in
                context.translateBy(x: -origin.x, y: -origin.y)
                for edge in shifted.edgeLayouts {
                    var line = Path()
                    line.move(to: edge.start)
                    line.addCurve(to: edge.end, control1: edge.c1, control2: edge.c2)
                    let ink = CanvasColors.color(edge.edge.color) ?? MacTokens.textMuted
                    context.stroke(line, with: .color(ink), lineWidth: 2)
                    if edge.edge.toArrow {
                        let tip = CanvasDocument.arrow(at: edge.end, edge.toSide)
                        var head = Path(); head.addLines(tip); head.closeSubpath()
                        context.fill(head, with: .color(ink))
                    }
                    if edge.edge.fromArrow {
                        let tip = CanvasDocument.arrow(at: edge.start, edge.fromSide)
                        var head = Path(); head.addLines(tip); head.closeSubpath()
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
            }
            .frame(width: extent.width, height: extent.height)
            .allowsHitTesting(false)
            ForEach(shifted.nodes.filter { !$0.isGroup }) { node in card(node, origin) }
        }
        .offset(x: origin.x, y: origin.y)
    }

    /// The edges' drawing surface: everything right and below the origin the board reaches.
    private func canvasExtent(_ document: CanvasDocument, from origin: CGPoint) -> CGSize {
        let maxX = document.nodes.map(\.frame.maxX).max() ?? 0
        let maxY = document.nodes.map(\.frame.maxY).max() ?? 0
        return CGSize(width: max(1, maxX - origin.x + 400), height: max(1, maxY - origin.y + 400))
    }

    private func moved(_ node: CanvasDocument.Node) -> CGRect {
        guard let dragging, dragging.id == node.id else { return node.frame }
        return node.frame.offsetBy(dx: dragging.delta.width, dy: dragging.delta.height)
    }

    private func card(_ node: CanvasDocument.Node, _ origin: CGPoint) -> some View {
        CanvasCardView(node: node, editing: editing == node.id) { text in
            editing = nil
            if let text { write { CanvasEdit.setText(&$0, id: node.id, text: text) } }
        }
        .frame(width: node.frame.width, height: node.frame.height)
        .offset(x: node.frame.minX - origin.x, y: node.frame.minY - origin.y)
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { value in dragging = (node.id, CGSize(width: value.translation.width, height: value.translation.height)) }
            .onEnded { value in
                dragging = nil
                let dx = value.translation.width.rounded(), dy = value.translation.height.rounded()
                guard dx != 0 || dy != 0 else { return }
                write { CanvasEdit.move(&$0, id: node.id, by: CGSize(width: dx, height: dy), carryingGroup: node.isGroup ? node.frame : nil) }
            })
        .onTapGesture(count: 2) {
            switch node.kind {
            case .file(let file, _): open(file)
            case .text: editing = node.id
            case .link(let url): if let link = URL(string: url) { NSWorkspace.shared.open(link) }
            case .group: break
            }
        }
    }

    @Environment(MacSession.self) private var session

    private func open(_ file: String) {
        if CanvasDocument.isCanvas(file) { session.go(.canvas(file)) } else if file.lowercased().hasSuffix(".md") { session.go(.note(file)) } else {
            NSWorkspace.shared.open(store.vault.url(for: file))
        }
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

    /// Changes the file's JSON in place: every key Kore doesn't touch is kept.
    private func write(_ change: (inout [String: Any]) -> Void) {
        let url = store.vault.url(for: path)
        guard let data = try? Data(contentsOf: url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        change(&root)
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]),
              (try? out.write(to: url, options: .atomic)) != nil else { return }
        Vault.wrote(url)
        load()
    }
}

/// Edits on a JSON Canvas root, by node id.
enum CanvasEdit {
    /// Moves a node; a moved group takes the cards inside it along (Kore's group drag).
    static func move(_ root: inout [String: Any], id: String, by delta: CGSize, carryingGroup group: CGRect?) {
        guard var nodes = root["nodes"] as? [[String: Any]] else { return }
        func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        for i in nodes.indices {
            let x = number(nodes[i]["x"]), y = number(nodes[i]["y"])
            let w = number(nodes[i]["width"]), h = number(nodes[i]["height"])
            let inside = group.map { $0.contains(CGRect(x: x, y: y, width: w, height: h)) } ?? false
            guard nodes[i]["id"] as? String == id || inside else { continue }
            nodes[i]["x"] = Int((x + delta.width).rounded())
            nodes[i]["y"] = Int((y + delta.height).rounded())
        }
        root["nodes"] = nodes
    }

    /// A card the toolbar adds (use-canvas-editing.ts add).
    enum NewCard {
        case file(String), text, group

        /// CANVAS_NOTE_SIZE, CANVAS_TEXT_SIZE, CANVAS_GROUP_SIZE in core canvas/edit.ts.
        var size: CGSize {
            switch self {
            case .file: CGSize(width: 400, height: 280)
            case .text: CGSize(width: 300, height: 160)
            case .group: CGSize(width: 720, height: 440)
            }
        }
    }

    static let grid: CGFloat = 20

    /// 16 hex digits, the length Obsidian writes.
    static func newNodeId() -> String {
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Centred on `center`, on the grid, then stepped down until it covers no card (canvasFreeSpot).
    static func freeSpot(center: CGPoint, size: CGSize, avoiding cards: [CGRect]) -> CGRect {
        func snap(_ v: CGFloat) -> CGFloat { (v / grid).rounded() * grid }
        var rect = CGRect(x: snap(center.x - size.width / 2), y: snap(center.y - size.height / 2), width: size.width, height: size.height)
        var step = 0
        while step < 100, cards.contains(where: { $0.intersects(rect) }) {
            rect.origin.y += grid * 2
            step += 1
        }
        return rect
    }

    static func add(_ root: inout [String: Any], id: String, rect: CGRect, card: NewCard) {
        var nodes = root["nodes"] as? [[String: Any]] ?? []
        var node: [String: Any] = ["id": id, "x": Int(rect.minX), "y": Int(rect.minY), "width": Int(rect.width), "height": Int(rect.height)]
        switch card {
        case .file(let path): node["type"] = "file"; node["file"] = path
        case .text: node["type"] = "text"; node["text"] = ""
        case .group: node["type"] = "group"; node["label"] = "Group"
        }
        nodes.append(node)
        root["nodes"] = nodes
    }

    static func setText(_ root: inout [String: Any], id: String, text: String) {
        guard var nodes = root["nodes"] as? [[String: Any]], let i = nodes.firstIndex(where: { $0["id"] as? String == id }) else { return }
        if nodes[i]["type"] as? String == "group" { nodes[i]["label"] = text } else { nodes[i]["text"] = text }
        root["nodes"] = nodes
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
                .padding(.horizontal, MacTokens.space3)
            FilterField(text: $query, placeholder: "Add note…", width: 248)
                .padding(.bottom, MacTokens.space1)
                .accessibilityIdentifier("canvas.notePicker")
            ForEach(notes) { note in
                PickRow(title: note.displayTitle, trailing: note.folder.isEmpty ? nil : note.folder) { pick(note) }
                    .padding(.horizontal, MacTokens.space3)
            }
            if notes.isEmpty {
                Text("No notes found").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
            }
        }
        .padding(MacTokens.space3)
        .frame(width: 272)
    }
}

/// The board's dots, spaced 24 at 100%, moving with the board.
/// One node (canvas-card.tsx): a group's outline and label, a text card's
/// Markdown, a note's title and first lines, a link's host.
private struct CanvasCardView: View {
    let node: CanvasDocument.Node
    let editing: Bool
    let commit: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var draft = ""
    @State private var noteText: String?

    var body: some View {
        let tint = CanvasColors.color(node.color)
        switch node.kind {
        case .group(let label):
            RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill((tint ?? MacTokens.surface).opacity(tint == nil ? 0.4 : 0.06))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(tint ?? MacTokens.border, lineWidth: 2).allowsHitTesting(false))
                .overlay(alignment: .topLeading) {
                    if let label {
                        Text(label)
                            .font(MacTokens.font(MacTokens.textLg, .medium))
                            .foregroundStyle(MacTokens.textSecondary)
                            .fixedSize()
                            .offset(y: -30)
                    }
                }
        default:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(MacTokens.surface)
                    .overlay(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill((tint ?? .clear).opacity(0.08))))
                .clipShape(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).strokeBorder(tint ?? MacTokens.border, lineWidth: 2).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case .text(let text):
            if editing {
                TextEditor(text: $draft)
                    .accessibilityIdentifier("canvas.textEditor")
                    .font(MacTokens.row)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .onAppear { draft = text }
                    .onSubmit { commit(draft == text ? nil : draft) }
                    .onKeyPress(.escape) { commit(draft == text ? nil : draft); return .handled }
                    .onDisappear { if draft != text { commit(draft) } }
            } else {
                MacMarkdownText(markdown: text)
                    .padding(.horizontal, MacTokens.space4)
                    .padding(.vertical, MacTokens.space3)
            }
        case .file(let file, _):
            if file.lowercased().hasSuffix(".md") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                        Text(((file as NSString).lastPathComponent as NSString).deletingPathExtension)
                            .font(MacTokens.row)
                            .foregroundStyle(MacTokens.text)
                            .lineLimit(1)
                    }
                    if let noteText {
                        Text(noteText)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textSecondary)
                            .lineSpacing(3)
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space3)
                .task(id: file) {
                    let lines = (try? store.vault.read(file)).map { NotePreview.readable($0, title: (((file as NSString).lastPathComponent) as NSString).deletingPathExtension) } ?? []
                    noteText = lines.prefix(8).joined(separator: "\n")
                }
            } else {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Paperclip", size: 16).foregroundStyle(MacTokens.textMuted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CanvasDocument.isCanvas(file) ? CanvasDocument.displayName(file) : (file as NSString).lastPathComponent)
                            .font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                        Text(CanvasDocument.isCanvas(file) ? "Canvas" : file).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .frame(maxHeight: .infinity)
            }
        case .link(let url):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    KoreIcon(name: "Link", size: 14).foregroundStyle(MacTokens.textMuted)
                    Text(URL(string: url)?.host() ?? url).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                }
                Text(url).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space4)
            .frame(maxHeight: .infinity)
        case .group:
            EmptyView()
        }
    }
}
