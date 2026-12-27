import AppKit
import SwiftUI

/// The vault as a map (Tauri's graph-map-screen.tsx): every note a dot in
/// its first tag's colour (GraphColors, named in the corner), sized by how
/// linked it is, with its name under it, and a line for each `[[link]]`
/// between two notes. Daily notes stay out unless the switch brings them in;
/// Find in graph dims every note that does not match. A click opens the note; drag pans, pinch or
/// ⌘-scroll zooms.
struct GraphPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @AppStorage("kore.mac.graphDaily") private var daily = false
    @State private var highlight = ""
    @State private var map: GraphMap?
    /// Where each note is, in layout units; moves while the map settles.
    @State private var points: [CGPoint] = []
    @State private var view = GraphViewport()
    @State private var hovered: Int?
    @State private var dragFrom: CGPoint?
    @State private var pinchFrom: GraphViewport?
    @State private var size: CGSize = .zero
    @State private var paint = GraphPaint()
    @State private var colors = GraphColors()
    /// How many notes on the map match what is typed: counted when either
    /// changes, not on every frame the header shares with the map.
    @State private var found: Int?
    /// The vault state the map was last laid out for; a kept page shown
    /// again with nothing changed keeps its map as it was.
    @State private var laidOut: String?

    var body: some View {
        VStack(spacing: 0) {
            GraphHeader(notes: map?.nodes.count, links: map?.links ?? 0, found: found, highlight: $highlight, daily: $daily)
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .frame(height: MacTokens.pageBar)
                .clipped()
            GeometryReader { geo in
                canvas
                    .onAppear { size = geo.size }
                    .onChange(of: geo.size) { _, new in
                        size = new
                        if !view.touched { view.fit(points, in: new) }
                    }
            }
            .clipped()
        }
        .onChange(of: query, count)
        // The tags are read after the notes are listed: a map drawn before
        // them takes their colours where it stands.
        .onChange(of: store.noteTags, tint)
        // A page out of sight lays nothing out: hiding it cancels the
        // settling, and showing it again picks up what changed meanwhile.
        .task(id: "\(mapKey)-\(visibility.front)") {
            guard visibility.front, laidOut != mapKey else { return }
            let key = mapKey
            await load(key: key)
            if !Task.isCancelled, visibility.front, key == mapKey { laidOut = key }
        }
    }

    private var mapKey: String { "\(store.revision)-\(daily)-\(store.notes.count)" }

    private var query: String { highlight.trimmingCharacters(in: .whitespaces).lowercased() }

    private func tint() {
        guard let map else { return }
        colors = GraphColors(noteTags: store.noteTags)
        paint.tint(map, with: colors, noteTags: store.noteTags)
    }

    private func count() { found = query.isEmpty || map == nil ? nil : paint.matches(query) }

    // MARK: Layout

    /// Reads the links, then lets the map settle where you can see it, as
    /// Tauri's does: the force layout runs off the main thread and hands a
    /// frame over about thirty times a second, the view fitting the map
    /// until you pan or zoom.
    private func load(key: String) async {
        let listed = store.notes, withDays = daily
        let tags = store.noteTags, vault = store.vault, layout = store.daily
        // The map, its paint (neighbours, label order) and the layout's start
        // are all worked out off the main thread: on a 5,000-note vault they
        // held the page's first frame.
        let result = await cancellableDetached { () -> (GraphMap, GraphPaint, ForceLayout)? in
            guard !Task.isCancelled else { return nil }
            // The list holds notes only; the days come from the index.
            let notes = withDays ? listed + (vault.index?.rows("SELECT \(NoteSummary.columns) FROM notes n WHERE n.kind = 'daily' ORDER BY n.mtime DESC", [], { NoteSummary($0) }) ?? []) : listed
            var built = GraphMap.build(notes: notes, tags: tags, vault: vault, layout: false)
            guard !Task.isCancelled else { return nil }
            for i in built.nodes.indices { built.nodes[i].isDaily = layout.date(of: built.nodes[i].path) != nil }
            let radii = built.incoming.map(GraphReadability.radius)
            let start = ForceLayout(radii: radii, edges: built.edges.map { ForceLayout.Edge(a: $0.0, b: $0.1, weight: Double(built.weights[Int64($0.0) << 32 | Int64($0.1)] ?? 1)) })
            return (built, GraphPaint(map: built), start)
        }
        // Left before the map was ready: nothing to show, and no main-thread
        // work landing on the page that is on screen now.
        guard !Task.isCancelled, visibility.front, key == mapKey,
              let (built, builtPaint, start) = result else { return }
        laidOut = nil
        paint = builtPaint
        map = built
        tint()
        count()
        hovered = nil
        view = GraphViewport()
        points = Self.points(start)
        view.fit(points, in: size)
        let frames = AsyncStream<[CGPoint]>(bufferingPolicy: .bufferingNewest(1)) { out in
            let work = Task.detached(priority: .userInitiated) {
                var force = start
                var shown = Date()
                while !force.settled && !Task.isCancelled {
                    force.tick()
                    if Date().timeIntervalSince(shown) > 1.0 / 30 {
                        out.yield(Self.points(force))
                        shown = Date()
                    }
                }
                if !Task.isCancelled { out.yield(Self.points(force)) }
                out.finish()
            }
            out.onTermination = { _ in work.cancel() }
        }
        for await frame in frames {
            guard !Task.isCancelled else { return }
            points = frame
            if !view.touched { view.fit(frame, in: size) }
        }
    }

    nonisolated private static func points(_ force: ForceLayout) -> [CGPoint] {
        zip(force.x, force.y).map { CGPoint(x: $0, y: $1) }
    }

    // MARK: Drawing

    @ViewBuilder private var canvas: some View {
        if let map, points.count == map.nodes.count {
            let state = GraphPaint.State(points: points, view: view, hovered: hovered, query: query)
            Canvas { context, canvasSize in
                paint.draw(state, in: &context, size: canvasSize)
            }
            .contentShape(Rectangle())
            .onPointerMove { at in
                hovered = at.flatMap { paint.hit($0, points: points, view: view) }
            }
            .onTapGesture(count: 2) { withAnimation(MacTokens.smooth) { view.touched = false; view.fit(points, in: size) } }
            .onTapGesture { at in
                if let i = paint.hit(at, points: points, view: view) { session.go(.note(map.nodes[i].path)) }
            }
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { drag in
                    let from = dragFrom ?? view.offset
                    dragFrom = from
                    view.offset = CGPoint(x: from.x + drag.translation.width, y: from.y + drag.translation.height)
                    view.touched = true
                }
                .onEnded { _ in dragFrom = nil })
            .gesture(MagnifyGesture()
                .onChanged { pinch in
                    let from = pinchFrom ?? view
                    pinchFrom = from
                    view = from.zoomed(by: pinch.magnification, about: pinch.startLocation)
                }
                .onEnded { _ in pinchFrom = nil })
            // Two fingers pan, ⌘ with the wheel zooms about the pointer (Tauri's map).
            .background(ScrollWheel { delta, at, zooms in
                if zooms {
                    view = view.zoomed(by: exp(delta.height / 200), about: at)
                } else {
                    view.offset.x += delta.width
                    view.offset.y += delta.height
                    view.touched = true
                }
            })
            .overlay(alignment: .bottomTrailing) {
                StripButton(icon: "Locate", help: "Show everything") {
                    withAnimation(MacTokens.smooth) { view.touched = false; view.fit(points, in: size) }
                }
                .floatingPill()
                .padding(MacTokens.space4)
            }
            .overlay(alignment: .bottomLeading) {
                GraphLegend(colors: colors)
                    .floatingWords(on: MacTokens.surface)
                    .padding(.leading, MacTokens.space6)
                    .padding(.bottom, MacTokens.space5)
                    // Clear of the button in the other corner.
                    .padding(.trailing, 64)
            }
        } else {
            ProgressView("Loading graph…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The Graph's top line. A view of its own: the map hands over thirty frames
/// a second while it settles, and none of them concerns it.
private struct GraphHeader: View {
    /// The map's notes; nil until it is read.
    let notes: Int?
    let links: Int
    /// How many match what is typed; nil while nothing is.
    let found: Int?
    @Binding var highlight: String
    @Binding var daily: Bool

    var body: some View {
        AdaptiveToolbar(title: "Graph") { content }
    }

    private var content: some View {
        HStack(spacing: MacTokens.space2) {
            PageTitle("Graph", count: notes.map {
                "\(ContextSources.count($0)), \(links.formatted()) link\(links == 1 ? "" : "s")"
            })
            Spacer(minLength: MacTokens.space2)
            HeaderSwitch(title: "Daily notes", on: $daily)
                .padding(.trailing, MacTokens.space2)
            FilterField(text: $highlight, placeholder: "Find in graph", found: found)
        }
    }
}

/// Where the map sits on screen: a scale (points per layout unit) and the
/// screen position of the layout's origin. `touched` once you pan or zoom,
/// after which the settling map stops refitting under your hand.
struct GraphViewport: Equatable {
    var scale: CGFloat = 1
    var offset: CGPoint = .zero
    var minScale: CGFloat = 0.15
    var touched = false
    static let maxScale: CGFloat = 4

    func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y) }
    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) }

    /// Frames every note in 85% of the canvas, never closer than 1.4.
    mutating func fit(_ points: [CGPoint], in size: CGSize) {
        guard !points.isEmpty, size.width > 0, size.height > 0 else { return }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        let fitted = min(Self.maxScale, size.width * 0.85 / max(maxX - minX, 1), size.height * 0.85 / max(maxY - minY, 1), 1.4)
        minScale = min(0.15, fitted)
        scale = fitted
        offset = CGPoint(x: size.width / 2 - (minX + maxX) / 2 * fitted, y: size.height / 2 - (minY + maxY) / 2 * fitted)
    }

    /// Zoomed by `factor` keeping the layout point under `at` where it is.
    func zoomed(by factor: CGFloat, about at: CGPoint) -> GraphViewport {
        var next = self
        let anchor = world(at)
        next.scale = min(Self.maxScale, max(minScale, scale * factor))
        next.offset = CGPoint(x: at.x - anchor.x * next.scale, y: at.y - anchor.y * next.scale)
        next.touched = true
        return next
    }
}

/// The full Graph's painter (Tauri's graph-map-canvas draw()): links under
/// the notes, faint on a dense map; notes in their tag's colour, hubs on
/// top; hovering lights a note's links and neighbours and lets the rest
/// recede; names in screen space at one size, offered most-linked first and
/// placed only where they clear the names already placed, so a dense map
/// shows its hubs instead of ink soup, and zooming in reveals the rest.
struct GraphPaint {
    struct State {
        let points: [CGPoint]
        let view: GraphViewport
        let hovered: Int?
        let query: String
    }

    private(set) var radii: [CGFloat] = []
    private var neighbours: [Set<Int>] = []
    private var labelOrder: [Int] = []
    private var always: Set<Int> = []
    private var hubFrom = Int.max
    private var inbound: [Int] = []
    private var titles: [String] = []
    private var lowered: [String] = []
    private var colors: [Color] = []
    private var isDaily: [Bool] = []
    private var emphasis: [Bool] = []
    private var edges: [(Int, Int)] = []
    private var edgeAlpha = 1.0

    init() {}

    init(map: GraphMap) {
        inbound = map.incoming
        radii = inbound.map { CGFloat(GraphReadability.radius($0)) }
        titles = map.nodes.map(\.title)
        lowered = titles.map { $0.lowercased() }
        isDaily = map.nodes.map(\.isDaily)
        emphasis = map.nodes.map(\.emphasis)
        edges = map.edges
        neighbours = Array(repeating: [], count: map.nodes.count)
        for (a, b) in map.edges { neighbours[a].insert(b); neighbours[b].insert(a) }
        hubFrom = GraphReadability.hubThreshold(inbound)
        labelOrder = inbound.indices.sorted { inbound[$0] > inbound[$1] }
        always = Set(labelOrder.prefix(GraphReadability.alwaysLabeledHubs).filter { inbound[$0] > 0 })
        edgeAlpha = GraphReadability.edgeAlpha(map.edges.count)
    }

    /// The nodes' inks, on the main thread: tokens read the window's
    /// accent and scheme, so the rest of the paint can be built off it. The
    /// tags are today's: the map can be older than them.
    @MainActor mutating func tint(_ map: GraphMap, with colors: GraphColors, noteTags: [String: [String]]) {
        self.colors = map.nodes.map { colors.ink(noteTags[$0.path]?.first ?? $0.tag) }
    }

    func matches(_ query: String) -> Int { lowered.count { $0.contains(query) } }

    private func isHub(_ i: Int) -> Bool { inbound[i] >= hubFrom }

    func hit(_ at: CGPoint, points: [CGPoint], view: GraphViewport) -> Int? {
        let p = view.world(at)
        let slop = 6 / view.scale
        var best: (Int, CGFloat)?
        for (i, q) in points.enumerated() {
            let d = hypot(q.x - p.x, q.y - p.y)
            if d <= radii[i] + slop, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    func draw(_ state: State, in context: inout GraphicsContext, size: CGSize) {
        let view = state.view, points = state.points
        let spot = state.hovered
        let near = spot.map { neighbours[$0] }
        let searching = !state.query.isEmpty
        let match = { (i: Int) -> Bool in searching && lowered[i].contains(state.query) }
        let screen = points.map(view.screen)
        let visible = CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)

        // Links: resting, receded, lit.
        // A single path with thousands of crossings makes Core Graphics
        // compute their intersections together. Bound that work per stroke
        // and composite opacity once so crossings keep the same weight.
        struct Links {
            var paths: [Path] = []
            var count = 0

            mutating func add(_ p: CGPoint, _ q: CGPoint) {
                if count % 128 == 0 { paths.append(Path()) }
                let i = paths.count - 1
                paths[i].move(to: p)
                paths[i].addLine(to: q)
                count += 1
            }

            func draw(in context: GraphicsContext, color: Color, opacity: Double, width: CGFloat = 1) {
                guard !paths.isEmpty else { return }
                var group = context
                group.opacity = opacity
                group.drawLayer { layer in
                    for path in paths { layer.stroke(path, with: .color(color), lineWidth: width) }
                }
            }
        }
        var base = Links(), receded = Links(), lit = Links()
        for (a, b) in edges {
            let p = screen[a], q = screen[b]
            guard visible.contains(p) || visible.contains(q) || CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y)).intersects(visible) else { continue }
            if let spot {
                if a == spot || b == spot { lit.add(p, q) } else { receded.add(p, q) }
            } else if searching && !(match(a) && match(b)) {
                receded.add(p, q)
            } else {
                base.add(p, q)
            }
        }
        base.draw(in: context, color: MacTokens.text, opacity: 0.13 * edgeAlpha)
        receded.draw(in: context, color: MacTokens.text, opacity: 0.13 * (spot == nil ? 0.2 : 0.35) * edgeAlpha)
        lit.draw(in: context, color: MacTokens.accent, opacity: 0.9, width: 1.6)

        // Notes, ordinary ones first and hubs on top, each ringed in the
        // surface so a cluster reads as separate dots.
        func circle(_ i: Int) {
            let p = screen[i]
            let r = max(1.5, radii[i] * view.scale)
            guard visible.contains(p) else { return }
            let lit = i == spot || emphasis[i] || match(i)
            let recede = (spot != nil && i != spot && !(near?.contains(i) ?? false)) || (searching && !match(i))
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            // Its tag's colour stays, as the legend says; found or pointed at, it is ringed.
            context.fill(dot, with: .color(colors[i].opacity(recede ? 0.3 : 1)))
            if lit {
                context.stroke(Path(ellipseIn: CGRect(x: p.x - r - 2, y: p.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)),
                               with: .color(MacTokens.accent), lineWidth: 1.5)
            } else if r > 3 { context.stroke(dot, with: .color(MacTokens.surface), lineWidth: 1) }
        }
        for i in screen.indices where !isHub(i) { circle(i) }
        for i in screen.indices where isHub(i) { circle(i) }

        // Names.
        var placed = LabelIndex()
        var tried = Set<Int>()
        let labelAll = titles.count <= GraphReadability.labelAllBelow
        func offer(_ i: Int, forced: Bool) {
            guard tried.insert(i).inserted else { return }
            let p = screen[i]
            let r = radii[i] * view.scale
            let spotlit = i == spot || emphasis[i]
            let dimmed = spot != nil && !spotlit && !(near?.contains(i) ?? false)
            let miss = searching && !match(i)
            if !forced {
                if dimmed || miss { return }
                if !labelAll && !always.contains(i) && r < GraphReadability.labelMinScreenRadius { return }
            }
            guard p.x > -200, p.x < size.width + 200, p.y > -40, p.y < size.height + 40 else { return }
            let strong = spotlit || isHub(i)
            let font = MacTokens.font(strong ? 12 : 11, strong ? .semibold : .medium)
            let ink = context.resolve(Text(titles[i]).font(font).foregroundStyle(strong ? MacTokens.text : MacTokens.textSecondary))
            let measured = ink.measure(in: CGSize(width: 400, height: 40))
            let w = min(measured.width, 400), h = measured.height
            let below = CGRect(x: p.x - w / 2, y: p.y + r + 3, width: w, height: h)
            let above = CGRect(x: p.x - w / 2, y: p.y - r - 3 - h, width: w, height: h)
            let slots = below.maxY > size.height && above.minY >= 0 ? [above, below] : [below, above]
            guard let rect = slots.first(where: { placed.fits($0) }) ?? (spotlit ? slots[0] : nil) else { return }
            placed.add(rect)
            // A halo in the canvas colour lifts the name off the links under it.
            let halo = context.resolve(Text(titles[i]).font(font).foregroundStyle(MacTokens.surface))
            var layer = context
            layer.opacity = dimmed || miss ? 0.3 : 1
            for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                layer.draw(halo, in: rect.offsetBy(dx: dx, dy: dy))
            }
            layer.draw(ink, in: rect)
        }
        if let spot { offer(spot, forced: true) }
        for i in emphasis.indices where emphasis[i] { offer(i, forced: true) }
        if let near { for i in labelOrder where near.contains(i) { offer(i, forced: true) } }
        if searching { for i in labelOrder where match(i) { offer(i, forced: spot == nil || (near?.contains(i) ?? false)) } }
        for i in labelOrder { offer(i, forced: false) }
    }
}

/// Screen-space label collisions in a grid of buckets (graph-readability's
/// createLabelIndex): a name checks its few neighbours, not every name.
private struct LabelIndex {
    private var buckets: [Int: [CGRect]] = [:]
    private let cell: CGFloat = 96

    private func keys(_ r: CGRect) -> [Int] {
        var out: [Int] = []
        for cx in Int(floor(r.minX / cell))...Int(floor(r.maxX / cell)) {
            for cy in Int(floor(r.minY / cell))...Int(floor(r.maxY / cell)) { out.append(cx &* 73_856_093 ^ cy &* 19_349_663) }
        }
        return out
    }

    func fits(_ r: CGRect) -> Bool {
        let padded = r.insetBy(dx: -6, dy: -3)
        return keys(padded).allSatisfy { key in !(buckets[key] ?? []).contains { $0.intersects(padded) } }
    }

    mutating func add(_ r: CGRect) {
        for key in keys(r) { buckets[key, default: []].append(r) }
    }
}

/// The scroll wheel over a view, as a local monitor so SwiftUI's own hover
/// and clicks keep working: the delta, where the pointer is (in the view),
/// and whether ⌘ is held (zoom rather than pan).
struct ScrollWheel: NSViewRepresentable {
    let action: (CGSize, CGPoint, Bool) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.action = action
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) { view.action = action }

    final class WheelView: NSView {
        var action: ((CGSize, CGPoint, Bool) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }
                // SwiftUI's y runs down; AppKit's up unless flipped.
                let at = CGPoint(x: local.x, y: self.isFlipped ? local.y : self.bounds.height - local.y)
                let zooms = event.modifierFlags.contains(.command)
                self.action?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), at, zooms)
                return nil
            }
        }
    }
}

/// A note's local graph drawn on a canvas: every dot with its name.
enum GraphDrawing {
    static func draw(_ map: GraphMap, in context: inout GraphicsContext, place: @escaping (CGPoint) -> CGPoint,
                     hovered: Int?, colors: GraphColors) {
        let point = { (i: Int) -> CGPoint in place(map.nodes[i].position) }
        var lines = Path()
        for edge in map.edges {
            lines.move(to: point(edge.0))
            lines.addLine(to: point(edge.1))
        }
        context.stroke(lines, with: .color(MacTokens.textMuted.opacity(0.55)), lineWidth: 1)
        for (i, node) in map.nodes.enumerated() {
            let p = point(i)
            let r = node.radius
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            // A tag is a ring, a note a dot.
            if node.isTag {
                context.fill(dot, with: .color(MacTokens.surface))
                context.stroke(dot, with: .color(colors.ink(node.tag)), lineWidth: 1.5)
            } else {
                context.fill(dot, with: .color(colors.ink(node.tag)))
            }
            if hovered == i || node.emphasis {
                context.stroke(Path(ellipseIn: CGRect(x: p.x - r - 3, y: p.y - r - 3, width: 2 * r + 6, height: 2 * r + 6)),
                               with: .color(MacTokens.accent), lineWidth: 1.5)
            }
            let label = Text(node.title)
                .font(MacTokens.font(MacTokens.text2xs, hovered == i || node.emphasis ? .semibold : .medium))
                .foregroundStyle(node.emphasis ? MacTokens.text : MacTokens.textSecondary)
            context.draw(label, at: CGPoint(x: p.x, y: p.y + r + 3), anchor: .top)
        }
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
        var isDaily = false
        /// The local graph shows tags too, by `#name`.
        var isTag: Bool { path.hasPrefix("#") }
        var position = CGPoint.zero
        var radius: CGFloat { 3.5 + min(4, CGFloat(degree).squareRoot() * 1.6) }
    }
    var nodes: [Node]
    var edges: [(Int, Int)]
    /// Links counted one way each, as Tauri's header counts them.
    var links = 0
    /// How many notes link to each node (Insights' most linked).
    var incoming: [Int] = []
    /// 2 for a pair that links both ways, keyed `a << 32 | b` for edge (a, b).
    var weights: [Int64: Int] = [:]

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
            guard !Task.isCancelled else { return GraphMap(nodes: [], edges: []) }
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
        var weights: [Int64: Int] = [:]
        for (a, b) in edges where directed.contains(Int64(a) << 32 | Int64(b)) && directed.contains(Int64(b) << 32 | Int64(a)) {
            weights[Int64(a) << 32 | Int64(b)] = 2
        }
        if laysOut { layout(&nodes, edges) }
        return GraphMap(nodes: nodes, edges: edges, links: directed.count, incoming: incoming, weights: weights)
    }

    /// Tauri's force layout (ForceLayout) settled at once, then put in the
    /// unit square: a note's local graph draws from this.
    static func layout(_ nodes: inout [Node], _ edges: [(Int, Int)]) {
        let n = nodes.count
        guard n > 0 else { return }
        var force = ForceLayout(radii: nodes.map { 3 + 1.5 * Double(min($0.degree, 100)).squareRoot() },
                                edges: edges.map { ForceLayout.Edge(a: $0.0, b: $0.1, weight: 1) })
        force.settle()
        for i in 0..<n { nodes[i].position = CGPoint(x: force.x[i], y: force.y[i]) }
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
