import SwiftUI

/// ••• > Local graph (local-graph-section.tsx as a page, Mario 2026-12-18:
/// it opens in a split beside the note): the note, the notes it links to and
/// the notes linking to it, one or two steps out, tags off by default. A
/// click opens a note or a tag's list; "Whole vault" hands off to the map.
struct LocalGraphPage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.localGraph.depth") private var depth = 1
    @AppStorage("kore.mac.localGraph.tags") private var tags = false
    @State private var graph: LocalGraph?
    @State private var hovered: Int?

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.top, MacTokens.space3)
            map
                .padding(MacTokens.space4)
        }
        .task(id: "\(path)-\(depth)-\(tags)-\(store.revision)") {
            let next = await LocalGraph.build(around: path, depth: depth, tags: tags, store: store)
            if !Task.isCancelled { graph = next }
        }
    }

    /// The title on the corner's row, the controls under it: a split pane
    /// is narrow, and one row cut every label short.
    private var header: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            PageTitle(store.note(at: path)?.displayTitle ?? "Local graph",
                      count: graph.map { "\($0.map.nodes.count) note\($0.map.nodes.count == 1 ? "" : "s")" + ($0.hidden > 0 ? " · +\($0.hidden) more" : "") })
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .clearsPaneCorner()
            HStack(spacing: 2) {
                ForEach([1, 2], id: \.self) { level in
                    GraphControl(label: level == 1 ? "1 step" : "2 steps", on: depth == level) { depth = level }
                }
                GraphControl(label: "Tags", on: tags) { tags.toggle() }
                Spacer(minLength: MacTokens.space2)
                GraphControl(label: "Whole vault", on: false) { session.go(.graph) }
            }
        }
    }

    @ViewBuilder private var map: some View {
        if let graph {
            if graph.map.nodes.count <= 1 {
                EmptyState(icon: "Graph", title: "No links yet", detail: "Notes this one links to, and notes linking here, show up on this map.")
                    .frame(maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let place = { (p: CGPoint) -> CGPoint in Self.place(p, in: geo.size) }
                    Canvas { context, _ in
                        GraphDrawing.draw(graph.map, in: &context, place: place, zoom: 1, hovered: hovered, query: "", labelsAll: true)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let at) = phase { hovered = GraphDrawing.nearest(graph.map, to: at, place: place) } else { hovered = nil }
                    }
                    .onTapGesture { at in
                        guard let i = GraphDrawing.nearest(graph.map, to: at, place: place) else { return }
                        let id = graph.map.nodes[i].path
                        if id.hasPrefix("#") { session.go(.tag(String(id.dropFirst()))) } else { session.open(.note(id)) }
                    }
                }
            }
        } else {
            Color.clear
        }
    }

    /// The layout's unit square onto the page, room left for names.
    private static func place(_ p: CGPoint, in size: CGSize) -> CGPoint {
        // Names are drawn centred under their dots: keep ~80 pt each side.
        let side = max(1, min(size.width - 160, size.height - 36))
        return CGPoint(x: size.width / 2 + (p.x - 0.5) * side, y: size.height / 2 - 6 + (p.y - 0.5) * side)
    }
}

private struct GraphControl: View {
    let label: String
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(on || hovering ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 28)
                .background(Capsule().fill(on ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// A note's neighbourhood: nodes by step from it, laid out off the main thread.
struct LocalGraph: Sendable {
    var map: GraphMap
    /// Neighbours left out past the cap.
    var hidden: Int

    /// Nodes past this stay out, counted in "+N more".
    static let cap = 40

    @MainActor
    static func build(around path: String, depth: Int, tags showsTags: Bool, store: VaultStore) async -> LocalGraph {
        let notes = store.notes
        let byPath = Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        guard let centre = byPath[path] else { return LocalGraph(map: GraphMap(nodes: [], edges: []), hidden: 0) }
        let vault = store.vault
        let noteTags = store.noteTags
        var order = [path]
        var step = [path: 0]
        var links = Set<[String]>()
        var hidden = 0
        var frontier = [centre]
        for level in 1...max(1, min(2, depth)) {
            var next: [NoteSummary] = []
            for note in frontier {
                let outgoing = await Task.detached(priority: .userInitiated) {
                    Array(vault.outgoingLinks(of: note.path))
                }.value
                let incoming = await store.backlinks(to: note).map(\.note.path)
                for other in Set(outgoing + incoming) where other != note.path {
                    if step[other] == nil {
                        guard order.count < cap else { hidden += 1; continue }
                        step[other] = level
                        order.append(other)
                        if let summary = byPath[other] { next.append(summary) }
                    }
                    links.insert([note.path, other].sorted())
                }
            }
            frontier = next
        }
        if showsTags {
            for note in order where !note.hasPrefix("#") {
                for tag in noteTags[note] ?? [] {
                    let id = "#" + tag
                    if step[id] == nil {
                        guard order.count < cap else { hidden += 1; continue }
                        step[id] = 1
                        order.append(id)
                    }
                    links.insert([note, id].sorted())
                }
            }
        }
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var nodes = order.map { id -> GraphMap.Node in
            if id.hasPrefix("#") { return GraphMap.Node(path: id, title: id, tag: String(id.dropFirst())) }
            let note = byPath[id]
            return GraphMap.Node(path: id, title: note?.displayTitle ?? ((id as NSString).lastPathComponent as NSString).deletingPathExtension,
                                 tag: noteTags[id]?.first, emphasis: id == path)
        }
        let edges = links.compactMap { pair -> (Int, Int)? in
            guard let a = place[pair[0]], let b = place[pair[1]] else { return nil }
            return (min(a, b), max(a, b))
        }
        for (a, b) in edges { nodes[a].degree += 1; nodes[b].degree += 1 }
        let laid = await Task.detached(priority: .userInitiated) {
            var nodes = nodes
            GraphMap.layout(&nodes, edges)
            return nodes
        }.value
        return LocalGraph(map: GraphMap(nodes: laid, edges: edges), hidden: hidden)
    }
}
