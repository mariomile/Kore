import SwiftUI

/// The open note's neighbourhood as a small map (local-graph-section.tsx):
/// the note, the notes it links to and the notes linking to it, one or two
/// steps out, tags off by default. A click opens a note or a tag's list;
/// "Open in Graph" hands off to the full map.
struct LocalGraphSection: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.localGraph.depth") private var depth = 1
    @AppStorage("kore.mac.localGraph.tags") private var tags = false
    @State private var graph: LocalGraph?
    @State private var hovered: Int?

    var body: some View {
        RailSection(title: "Local graph") {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                map.frame(height: 208)
                controls
            }
            .padding(.vertical, MacTokens.space1)
        }
        .task(id: "\(path)-\(depth)-\(tags)-\(store.revision)") {
            let next = await LocalGraph.build(around: path, depth: depth, tags: tags, store: store)
            if !Task.isCancelled { graph = next }
        }
    }

    @ViewBuilder private var map: some View {
        if let graph {
            if graph.map.nodes.count <= 1 {
                Text("No links yet.")
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.vertical, MacTokens.space2)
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
                        if id.hasPrefix("#") { session.go(.tag(String(id.dropFirst()))) } else if id != path { session.go(.note(id)) }
                    }
                }
            }
        } else {
            Color.clear
        }
    }

    private var controls: some View {
        HStack(spacing: 2) {
            ForEach([1, 2], id: \.self) { level in
                GraphControl(label: "\(level)", on: depth == level) { depth = level }
                    .accessibilityLabel("Depth \(level)")
            }
            GraphControl(label: "Tags", on: tags) { tags.toggle() }
            if let hidden = graph?.hidden, hidden > 0 {
                Text("+\(hidden) more").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    .padding(.horizontal, MacTokens.space1)
            }
            Spacer(minLength: 0)
            GraphControl(label: "Open in Graph", on: false) { session.go(.graph) }
        }
    }

    /// The layout's unit square onto the section, room left for names.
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
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(on || hovering ? MacTokens.text : MacTokens.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(on || hovering ? MacTokens.surfaceActive : .clear))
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
        let index = await Task.detached(priority: .userInitiated) { GraphMap.resolver(notes) }.value
        for level in 1...max(1, min(2, depth)) {
            var next: [NoteSummary] = []
            for note in frontier {
                let outgoing = await Task.detached(priority: .userInitiated) {
                    let text = (try? vault.read(note.path)) ?? ""
                    return Vault.linkTargets(text).compactMap { index[$0].map { notes[$0].path } }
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
