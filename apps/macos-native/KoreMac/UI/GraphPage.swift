import SwiftUI

/// The vault as a map (Tauri's graph-map-screen.tsx): every note a dot in
/// its first tag's colour, sized by how linked it is, with its name under
/// it, and a line for each `[[link]]` between two notes. Daily notes stay
/// out unless the switch brings them in; the Highlight field dims every
/// note that does not match. A click opens the note; drag pans, pinch or
/// ⌘-scroll zooms.
struct GraphPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.graphDaily") private var daily = false
    @State private var highlight = ""
    @State private var map: GraphMap?
    @State private var hovered: Int?
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .frame(height: 56)
                .clipped()
            GeometryReader { geo in
                canvas(in: geo.size)
            }
        }
        .task(id: "\(store.revision)-\(daily)-\(store.notes.count)") {
            let notes = store.notes.filter { daily || store.daily.date(of: $0.path) == nil }
            let tags = store.noteTags
            let vault = store.vault
            map = await Task.detached(priority: .userInitiated) { GraphMap.build(notes: notes, tags: tags, vault: vault) }.value
        }
    }

    private var header: some View {
        HStack(spacing: MacTokens.space2) {
            Text("Graph")
                .font(MacTokens.headline)
                .foregroundStyle(MacTokens.text)
                .fixedSize()
            // The counts give way first when the page is narrow, so the
            // Highlight field and the switch always stay whole.
            if let map {
                Text("\(map.nodes.count) note\(map.nodes.count == 1 ? "" : "s") · \(map.links) link\(map.links == 1 ? "" : "s")")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            Spacer(minLength: MacTokens.space2)
            FilterField(text: $highlight, placeholder: "Highlight", width: 92)
                .fixedSize()
            Toggle(isOn: $daily) {
                Text("Daily notes").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.text)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(MacTokens.accent)
            .fixedSize()
        }
    }

    // MARK: Drawing

    @ViewBuilder private func canvas(in size: CGSize) -> some View {
        if let map {
            let fit = fitting(map, in: size)
            let query = highlight.trimmingCharacters(in: .whitespaces).lowercased()
            Canvas { context, _ in
                GraphDrawing.draw(map, in: &context, place: { place($0, fit) }, zoom: zoom, hovered: hovered, query: query)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let at) = phase { hovered = nearest(map, to: at, fit) } else { hovered = nil }
            }
            .onTapGesture { at in
                if let i = nearest(map, to: at, fit) { session.go(.note(map.nodes[i].path)) }
            }
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { offset = CGSize(width: dragStart.width + $0.translation.width, height: dragStart.height + $0.translation.height) }
                .onEnded { _ in dragStart = offset })
            .gesture(MagnifyGesture()
                .onChanged { zoom = min(6, max(0.3, zoomStart * $0.magnification)) }
                .onEnded { _ in zoomStart = zoom })
            .onTapGesture(count: 2) { withAnimation(MacTokens.swift) { zoom = 1; zoomStart = 1; offset = .zero; dragStart = .zero } }
        } else {
            Color.clear
        }
    }

    /// The layout's unit square onto the canvas, with room for labels.
    private struct Fit { let scale: CGFloat; let origin: CGPoint }

    private func fitting(_ map: GraphMap, in size: CGSize) -> Fit {
        // Room for the widest labels on the sides, a dot and a line on top and bottom.
        let side = max(1, min(size.width - 200, size.height - 96))
        let scale = side * zoom
        return Fit(scale: scale, origin: CGPoint(x: size.width / 2 + offset.width, y: size.height / 2 + offset.height))
    }

    private func place(_ p: CGPoint, _ fit: Fit) -> CGPoint {
        CGPoint(x: fit.origin.x + (p.x - 0.5) * fit.scale, y: fit.origin.y + (p.y - 0.5) * fit.scale)
    }

    private func nearest(_ map: GraphMap, to at: CGPoint, _ fit: Fit) -> Int? {
        GraphDrawing.nearest(map, to: at) { place($0, fit) }
    }
}

/// A graph map drawn on a canvas: the full Graph page and the rail's local
/// graph draw the same dots, lines and names.
enum GraphDrawing {
    static func draw(_ map: GraphMap, in context: inout GraphicsContext, place: @escaping (CGPoint) -> CGPoint,
                     zoom: CGFloat, hovered: Int?, query: String, labelsAll: Bool = false) {
        let point = { (i: Int) -> CGPoint in place(map.nodes[i].position) }
        let lit = { (i: Int) -> Bool in query.isEmpty || map.nodes[i].title.lowercased().contains(query) }
        var lines = Path()
        for edge in map.edges {
            lines.move(to: point(edge.0))
            lines.addLine(to: point(edge.1))
        }
        context.stroke(lines, with: .color(MacTokens.textMuted.opacity(query.isEmpty ? 0.55 : 0.2)), lineWidth: 1)
        let showsAll = labelsAll || map.nodes.count <= 160 || zoom > 1.6
        for (i, node) in map.nodes.enumerated() {
            let p = point(i)
            let r = node.radius * min(1.6, max(0.8, zoom))
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            let on = lit(i)
            context.fill(dot, with: .color(color(node).opacity(on ? 1 : 0.2)))
            if hovered == i || node.emphasis {
                context.stroke(Path(ellipseIn: CGRect(x: p.x - r - 3, y: p.y - r - 3, width: 2 * r + 6, height: 2 * r + 6)),
                               with: .color(MacTokens.accent), lineWidth: 1.5)
            }
            guard showsAll || hovered == i || node.degree >= 3 || (!query.isEmpty && on) else { continue }
            let label = Text(node.title)
                .font(MacTokens.font(MacTokens.text2xs, hovered == i || node.emphasis ? .semibold : .medium))
                .foregroundStyle((node.emphasis ? MacTokens.text : MacTokens.textSecondary).opacity(on ? 1 : 0.35))
            context.draw(label, at: CGPoint(x: p.x, y: p.y + r + 3), anchor: .top)
        }
    }

    static func color(_ node: GraphMap.Node) -> Color {
        guard let tag = node.tag else { return MacTokens.textMuted }
        return MacTokens.optionDot(OptionColor.hashed(tag))
    }

    static func nearest(_ map: GraphMap, to at: CGPoint, place: (CGPoint) -> CGPoint) -> Int? {
        var best: (Int, CGFloat)?
        for (i, node) in map.nodes.enumerated() {
            let p = place(node.position)
            let d = hypot(p.x - at.x, p.y - at.y)
            if d <= max(10, node.radius + 6), d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }
}

/// The notes and their links, laid out once off the main thread.
struct GraphMap: Sendable {
    struct Node: Sendable {
        let path: String
        let title: String
        let tag: String?
        var degree = 0
        /// The local graph's centre note, ringed and named in full ink.
        var emphasis = false
        var position = CGPoint.zero
        var radius: CGFloat { 3.5 + min(4, CGFloat(degree).squareRoot() * 1.6) }
    }
    var nodes: [Node]
    var edges: [(Int, Int)]
    /// Links counted one way each, as Tauri's header counts them.
    var links = 0
    /// How many notes link to each node (Insights' most linked).
    var incoming: [Int] = []

    private static let link = try! NSRegularExpression(pattern: #"\[\[([^\]|#\n]+)"#)
    private static let hashtag = try! NSRegularExpression(pattern: #"(?<![\w/#&])#([\p{L}\p{N}_][\p{L}\p{N}_/-]*)"#)

    /// `[[target]]` (lowercased file name, path, title or alias) → note index.
    static func resolver(_ notes: [NoteSummary]) -> [String: Int] {
        var index: [String: Int] = [:]
        for (i, note) in notes.enumerated() {
            let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
            index[stem] = index[stem] ?? i
            index[String(note.path.dropLast(3)).lowercased()] = i
            index[note.title.lowercased()] = index[note.title.lowercased()] ?? i
            for alias in note.aliases { index[alias.lowercased()] = index[alias.lowercased()] ?? i }
        }
        return index
    }

    static func build(notes: [NoteSummary], tags: [String: [String]], vault: Vault, layout laysOut: Bool = true) -> GraphMap {
        let index = resolver(notes)
        var nodes: [Node] = []
        var seen = Set<Int64>()
        var edges: [(Int, Int)] = []
        var directed = Set<Int64>()
        for (i, note) in notes.enumerated() {
            let text = (try? vault.read(note.path)) ?? ""
            let ns = text as NSString
            var tag = tags[note.path]?.first
            if tag == nil, let m = hashtag.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                tag = ns.substring(with: m.range(at: 1)).lowercased()
            }
            nodes.append(Node(path: note.path, title: note.displayTitle, tag: tag))
            for m in link.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let target = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
                guard let j = index[target], j != i else { continue }
                directed.insert(Int64(i) << 32 | Int64(j))
                let key = Int64(min(i, j)) << 32 | Int64(max(i, j))
                if seen.insert(key).inserted { edges.append((min(i, j), max(i, j))) }
            }
        }
        for (a, b) in edges { nodes[a].degree += 1; nodes[b].degree += 1 }
        var incoming = Array(repeating: 0, count: nodes.count)
        for pair in directed { incoming[Int(pair & 0xFFFF_FFFF)] += 1 }
        if laysOut { layout(&nodes, edges) }
        return GraphMap(nodes: nodes, edges: edges, links: directed.count, incoming: incoming)
    }

    /// Fruchterman–Reingold from a sunflower start, in the unit square; a
    /// big vault keeps the sunflower and only lets its links pull.
    static func layout(_ nodes: inout [Node], _ edges: [(Int, Int)]) {
        let n = nodes.count
        guard n > 0 else { return }
        let golden = CGFloat.pi * (3 - 5.0.squareRoot())
        for i in 0..<n {
            let r = (CGFloat(i) + 0.5).squareRoot() / CGFloat(n).squareRoot() * 0.5
            let a = CGFloat(i) * golden
            nodes[i].position = CGPoint(x: 0.5 + r * cos(a), y: 0.5 + r * sin(a))
        }
        guard n > 1 else { return }
        let k = (1 / CGFloat(n)).squareRoot() * 0.9
        let repel = n <= 900
        let rounds = n <= 300 ? 300 : n <= 900 ? 120 : 60
        var temperature: CGFloat = 0.1
        var move = [CGPoint](repeating: .zero, count: n)
        for _ in 0..<rounds {
            for i in 0..<n { move[i] = .zero }
            if repel {
                for i in 0..<n {
                    for j in (i + 1)..<n {
                        var dx = nodes[i].position.x - nodes[j].position.x
                        var dy = nodes[i].position.y - nodes[j].position.y
                        var d = (dx * dx + dy * dy).squareRoot()
                        if d < 1e-4 { dx = 1e-3; dy = 0; d = 1e-3 }
                        let f = k * k / d
                        move[i].x += dx / d * f; move[i].y += dy / d * f
                        move[j].x -= dx / d * f; move[j].y -= dy / d * f
                    }
                }
            }
            for (a, b) in edges {
                let dx = nodes[a].position.x - nodes[b].position.x
                let dy = nodes[a].position.y - nodes[b].position.y
                let d = max(1e-4, (dx * dx + dy * dy).squareRoot())
                // A spring with a rest length twice the repulsion's reach, so
                // linked notes sit apart enough to read both names (Tauri's map).
                let f = (d - 2 * k) * 0.5
                move[a].x -= dx / d * f; move[a].y -= dy / d * f
                move[b].x += dx / d * f; move[b].y += dy / d * f
            }
            for i in 0..<n {
                // A gentle pull to the centre keeps unlinked notes on the page.
                move[i].x += (0.5 - nodes[i].position.x) * k * 0.6
                move[i].y += (0.5 - nodes[i].position.y) * k * 0.6
                let d = max(1e-4, (move[i].x * move[i].x + move[i].y * move[i].y).squareRoot())
                let step = min(d, temperature)
                nodes[i].position.x += move[i].x / d * step
                nodes[i].position.y += move[i].y / d * step
            }
            temperature *= 0.98
        }
        // Back into the unit square.
        let xs = nodes.map(\.position.x), ys = nodes.map(\.position.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let span = max(1e-4, max(maxX - minX, maxY - minY))
        for i in 0..<n {
            nodes[i].position = CGPoint(x: 0.5 + (nodes[i].position.x - (minX + maxX) / 2) / span,
                                        y: 0.5 + (nodes[i].position.y - (minY + maxY) / 2) / span)
        }
    }
}
