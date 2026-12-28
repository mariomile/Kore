import Foundation

/// The Graph's force layout, Tauri's lib/graph-layout.ts in Swift: springs
/// along links, short-range repulsion through a Barnes–Hut quadtree with a
/// cutoff (far notes ignore each other, so unlinked notes stay near the
/// middle instead of being flung out to a ring), gentle gravity, circle
/// collision, a per-tick travel cap and a cooling temperature. Deterministic:
/// notes start on a golden-angle spiral, so a vault always settles into the
/// same picture. Positions are in layout units (a spring is 110 long).
struct ForceLayout: Sendable {
    static let springLength = 110.0
    static let springStrength = 0.06
    static let repulsion = 5200.0
    static let cutoff = 320.0
    static let gravity = 0.015
    static let damping = 0.6
    static let decay = 0.985
    static let settledAlpha = 0.02
    static let maxStep = 24.0
    static let collisionPadding = 2.0
    static let collisionStrength = 0.35
    static let openingAngle = 0.9
    static let leafCapacity = 8
    static let maxDepth = 24

    var x: [Double]
    var y: [Double]
    private var vx: [Double]
    private var vy: [Double]
    let radii: [Double]
    let edges: [Edge]
    private(set) var alpha = 1.0

    struct Edge: Sendable { let a: Int; let b: Int; let weight: Double }

    var settled: Bool { alpha < Self.settledAlpha || x.isEmpty }

    init(radii: [Double], edges: [Edge]) {
        let n = radii.count
        let golden = Double.pi * (3 - 5.0.squareRoot())
        x = (0..<n).map { 26 * Double($0 + 1).squareRoot() * cos(Double($0) * golden) }
        y = (0..<n).map { 26 * Double($0 + 1).squareRoot() * sin(Double($0) * golden) }
        vx = Array(repeating: 0, count: n)
        vy = Array(repeating: 0, count: n)
        self.radii = radii
        self.edges = edges
    }

    /// Runs to rest (a local graph, a small vault), at most `limit` ticks.
    mutating func settle(limit: Int = 600) {
        var ticks = 0
        while !settled && ticks < limit { tick(); ticks += 1 }
    }

    mutating func tick() {
        let n = x.count
        guard n > 0, !settled else { return }
        let tree = QuadTree(x: x, y: y)
        let cut2 = Self.cutoff * Self.cutoff
        for i in 0..<n {
            var fx = -x[i] * Self.gravity, fy = -y[i] * Self.gravity
            var cx = 0.0, cy = 0.0
            tree.repel(i, x: x, y: y, radii: radii, cut2: cut2, fx: &fx, fy: &fy, cx: &cx, cy: &cy)
            vx[i] = (vx[i] + fx * alpha) * Self.damping + cx
            vy[i] = (vy[i] + fy * alpha) * Self.damping + cy
        }
        for edge in edges {
            let dx = x[edge.b] - x[edge.a], dy = y[edge.b] - y[edge.a]
            let d = (dx * dx + dy * dy).squareRoot().nonZero
            let emphasis = 1 + min(edge.weight - 1, 3) * 0.25
            let pull = (d - Self.springLength) * Self.springStrength * emphasis * alpha
            let ux = dx / d * pull, uy = dy / d * pull
            vx[edge.a] += ux; vy[edge.a] += uy
            vx[edge.b] -= ux; vy[edge.b] -= uy
        }
        for i in 0..<n {
            let speed = (vx[i] * vx[i] + vy[i] * vy[i]).squareRoot()
            if speed > Self.maxStep { vx[i] *= Self.maxStep / speed; vy[i] *= Self.maxStep / speed }
            x[i] += vx[i]
            y[i] += vy[i]
        }
        alpha *= Self.decay
    }
}

private extension Double {
    var nonZero: Double { self == 0 ? 1 : self }
}

/// The repulsion quadtree over node indexes, in flat arrays.
private struct QuadTree {
    private var bx: [Double] = [], by: [Double] = [], size: [Double] = []
    private var mass: [Double] = [], mx: [Double] = [], my: [Double] = []
    /// First child cell and child count; a leaf has none and owns
    /// `order[start ..< start + count]`.
    private var firstChild: [Int] = [], childCount: [Int] = []
    private var start: [Int] = [], count: [Int] = []
    private var children: [Int] = []
    private var order: [Int]

    init(x: [Double], y: [Double]) {
        order = Array(x.indices)
        guard let minX = x.min(), let maxX = x.max(), let minY = y.min(), let maxY = y.max() else { return }
        let side = max(maxX - minX, maxY - minY, 1) * 1.000001
        _ = build(0, order.count, minX, minY, side, 0, x, y)
    }

    private mutating func build(_ lo: Int, _ hi: Int, _ x0: Double, _ y0: Double, _ side: Double, _ depth: Int, _ x: [Double], _ y: [Double]) -> Int {
        var sx = 0.0, sy = 0.0
        for k in lo..<hi { sx += x[order[k]]; sy += y[order[k]] }
        let cell = bx.count
        let m = Double(hi - lo)
        bx.append(x0); by.append(y0); size.append(side)
        mass.append(m); mx.append(sx / m); my.append(sy / m)
        firstChild.append(-1); childCount.append(0); start.append(lo); count.append(hi - lo)
        guard hi - lo > ForceLayout.leafCapacity, depth < ForceLayout.maxDepth else { return cell }
        let half = side / 2
        var buckets: [[Int]] = [[], [], [], []]
        for k in lo..<hi {
            let i = order[k]
            buckets[(x[i] < x0 + half ? 0 : 1) + (y[i] < y0 + half ? 0 : 2)].append(i)
        }
        var at = lo
        var made: [Int] = []
        for (q, bucket) in buckets.enumerated() where !bucket.isEmpty {
            for i in bucket { order[at] = i; at += 1 }
            let from = at - bucket.count
            made.append(build(from, at, x0 + Double(q % 2) * half, y0 + Double(q / 2) * half, half, depth + 1, x, y))
        }
        firstChild[cell] = children.count
        childCount[cell] = made.count
        children.append(contentsOf: made)
        return cell
    }

    func repel(_ i: Int, x: [Double], y: [Double], radii: [Double], cut2: Double,
               fx: inout Double, fy: inout Double, cx: inout Double, cy: inout Double) {
        guard !bx.isEmpty else { return }
        var stack = [0]
        let px = x[i], py = y[i]
        while let cell = stack.popLast() {
            let ox = max(bx[cell] - px, 0, px - (bx[cell] + size[cell]))
            let oy = max(by[cell] - py, 0, py - (by[cell] + size[cell]))
            if ox * ox + oy * oy > cut2 { continue }
            if firstChild[cell] < 0 {
                for k in start[cell]..<(start[cell] + count[cell]) {
                    let j = order[k]
                    if j == i { continue }
                    var dx = px - x[j], dy = py - y[j]
                    var d2 = dx * dx + dy * dy
                    if d2 == 0 { dx = i % 2 == 0 ? 0.5 : -0.5; dy = 0.5; d2 = 0.5 }
                    if d2 > cut2 { continue }
                    let d = d2.squareRoot()
                    let f = ForceLayout.repulsion / d2
                    fx += dx / d * f; fy += dy / d * f
                    if !radii.isEmpty {
                        let reach = radii[i] + radii[j] + ForceLayout.collisionPadding
                        if d < reach {
                            let push = (reach - d) * ForceLayout.collisionStrength * 0.5
                            cx += dx / d * push; cy += dy / d * push
                        }
                    }
                }
                continue
            }
            let dx = px - mx[cell], dy = py - my[cell]
            let d2 = dx * dx + dy * dy
            let inside = ox == 0 && oy == 0
            if !inside && size[cell] * size[cell] < ForceLayout.openingAngle * ForceLayout.openingAngle * d2 {
                if d2 <= cut2 && d2 > 0 {
                    let d = d2.squareRoot()
                    let f = ForceLayout.repulsion * mass[cell] / d2
                    fx += dx / d * f; fy += dy / d * f
                }
                continue
            }
            for c in firstChild[cell]..<(firstChild[cell] + childCount[cell]) { stack.append(children[c]) }
        }
    }
}

/// Tauri's lib/graph-readability.ts: how big a note draws, which notes are
/// hubs, how loud the links are.
enum GraphReadability {
    /// A node's radius in layout units: square-root growth up to 100 links in.
    static func radius(_ inbound: Int) -> Double { 3 + 1.5 * Double(min(max(inbound, 0), 100)).squareRoot() }

    /// The inbound count from which a note is a hub: the top 2% of linked
    /// notes, never under 5.
    static func hubThreshold(_ inbound: [Int]) -> Int {
        let linked = inbound.filter { $0 > 0 }.sorted(by: >)
        guard !linked.isEmpty else { return .max }
        let rank = max(0, Int((Double(linked.count) * 0.02).rounded(.up)) - 1)
        return max(5, linked[min(rank, linked.count - 1)])
    }

    /// Resting link opacity: thousands of strokes fade so the dots still read.
    static func edgeAlpha(_ count: Int) -> Double {
        guard count > 1000 else { return 1 }
        let t = min(1, log(Double(count) / 1000) / log(20))
        return 1 - 0.65 * t
    }

    static let labelMinScreenRadius = 7.0
    static let alwaysLabeledHubs = 10
    static let labelAllBelow = 60
}
