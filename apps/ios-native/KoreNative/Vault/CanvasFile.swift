import CoreGraphics
import Foundation

/// A `.canvas` file (JSON Canvas 1.0, as Obsidian writes it), read the way
/// core's canvas/canvas-file.ts reads it: leniently, a node or edge that
/// lacks what it needs to be drawn is skipped rather than failing the board.
struct CanvasDocument: Equatable, Sendable {
    enum Side: String, Sendable, CaseIterable { case top, right, bottom, left }

    /// A text card's flowchart shape, as the Advanced Canvas plugin stores it
    /// (`styleAttributes.shape`, core's CanvasShape); nil is the rounded rectangle.
    enum Shape: String, Sendable, CaseIterable { case pill, diamond, circle, parallelogram }

    struct Node: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text(String)
            /// A vault path, and a `#heading` within it (without the `#`).
            case file(String, subpath: String?)
            case link(String)
            case group(label: String?)
        }
        let id: String
        let frame: CGRect
        /// A preset `"1"`–`"6"` or a hex colour, as written.
        let color: String?
        let kind: Kind
        /// A text card's shape; nil for the rounded rectangle and any shape Kore doesn't draw.
        var shape: Shape? = nil

        var isGroup: Bool { if case .group = kind { true } else { false } }
        var isTextCard: Bool { if case .text = kind { true } else { false } }
    }

    struct Edge: Identifiable, Equatable, Sendable {
        let id: String
        let from: String
        let to: String
        let fromSide: Side?
        let toSide: Side?
        let fromArrow: Bool
        let toArrow: Bool
        let color: String?
        let label: String?
    }

    /// In z-order, as the file lists them.
    let nodes: [Node]
    /// Only edges whose two ends are nodes here.
    let edges: [Edge]

    struct Malformed: Error {}

    /// Throws only when the text is not a JSON object; empty text is an empty board.
    static func parse(_ source: String) throws -> CanvasDocument {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return CanvasDocument(nodes: [], edges: []) }
        guard let data = source.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Malformed() }
        let nodes = (root["nodes"] as? [Any] ?? []).compactMap(node)
        let ids = Set(nodes.map(\.id))
        let edges = (root["edges"] as? [Any] ?? []).compactMap { edge($0, ids) }
        return CanvasDocument(nodes: nodes, edges: edges)
    }

    /// The box every node fits in, or nil for an empty board.
    var bounds: CGRect? {
        nodes.map(\.frame).reduce(nil) { $0?.union($1) ?? $1 }
    }

    static func isCanvas(_ path: String) -> Bool {
        (path.split(separator: "#").first.map(String.init) ?? path).trimmingCharacters(in: .whitespaces).lowercased().hasSuffix(".canvas")
    }

    static func displayName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        for ext in [".canvas", ".base"] where name.lowercased().hasSuffix(ext) { return String(name.dropLast(ext.count)) }
        return name
    }

    // MARK: Reading

    private static func text(_ value: Any?) -> String? {
        guard let value = value as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    private static func number(_ value: Any?) -> CGFloat? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        let double = value.doubleValue
        return double.isFinite ? CGFloat(double) : nil
    }

    private static func node(_ raw: Any) -> Node? {
        guard let data = raw as? [String: Any], let id = text(data["id"]),
              let x = number(data["x"]), let y = number(data["y"]),
              let width = number(data["width"]), let height = number(data["height"]),
              width > 0, height > 0 else { return nil }
        let kind: Node.Kind
        switch data["type"] as? String {
        case "text":
            kind = .text(data["text"] as? String ?? "")
            let shape = ((data["styleAttributes"] as? [String: Any])?["shape"] as? String).flatMap(Shape.init(rawValue:))
            return Node(id: id, frame: CGRect(x: x, y: y, width: width, height: height), color: text(data["color"]), kind: kind, shape: shape)
        case "file":
            guard let file = text(data["file"]) else { return nil }
            let subpath = text(data["subpath"]).map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            kind = .file(file, subpath: subpath?.isEmpty == true ? nil : subpath)
        case "link":
            guard let url = text(data["url"]) else { return nil }
            kind = .link(url)
        case "group": kind = .group(label: text(data["label"]))
        default: return nil
        }
        return Node(id: id, frame: CGRect(x: x, y: y, width: width, height: height), color: text(data["color"]), kind: kind)
    }

    private static func edge(_ raw: Any, _ ids: Set<String>) -> Edge? {
        guard let data = raw as? [String: Any], let id = text(data["id"]),
              let from = text(data["fromNode"]), let to = text(data["toNode"]),
              ids.contains(from), ids.contains(to) else { return nil }
        return Edge(id: id, from: from, to: to,
                    fromSide: (data["fromSide"] as? String).flatMap(Side.init(rawValue:)),
                    toSide: (data["toSide"] as? String).flatMap(Side.init(rawValue:)),
                    fromArrow: data["fromEnd"] as? String == "arrow",
                    toArrow: data["toEnd"] as? String != "none",
                    color: text(data["color"]), label: text(data["label"]))
    }
}

// MARK: Geometry (core's canvas/geometry.ts)

extension CanvasDocument {
    struct EdgeLayout: Identifiable {
        let edge: Edge
        let start: CGPoint, c1: CGPoint, c2: CGPoint, end: CGPoint
        let fromSide: Side, toSide: Side
        var id: String { edge.id }

        /// The curve's middle, where its label sits.
        var middle: CGPoint {
            func at(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                0.125 * a + 0.375 * b + 0.375 * c + 0.125 * d
            }
            return CGPoint(x: at(start.x, c1.x, c2.x, end.x), y: at(start.y, c1.y, c2.y, end.y))
        }
    }

    static func normal(_ side: Side) -> CGPoint {
        switch side {
        case .top: CGPoint(x: 0, y: -1)
        case .right: CGPoint(x: 1, y: 0)
        case .bottom: CGPoint(x: 0, y: 1)
        case .left: CGPoint(x: -1, y: 0)
        }
    }

    static func anchor(_ rect: CGRect, _ side: Side) -> CGPoint {
        switch side {
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    /// The side of `rect` that faces `toward`, for an edge that names none.
    static func facing(_ rect: CGRect, _ toward: CGRect) -> Side {
        let dx = (toward.midX - rect.midX) / max(rect.width, 1)
        let dy = (toward.midY - rect.midY) / max(rect.height, 1)
        if abs(dx) >= abs(dy) { return dx >= 0 ? .right : .left }
        return dy >= 0 ? .bottom : .top
    }

    var edgeLayouts: [EdgeLayout] {
        let byId = Dictionary(nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        return edges.compactMap { edge in
            guard let from = byId[edge.from], let to = byId[edge.to] else { return nil }
            let fromSide = edge.fromSide ?? Self.facing(from, to)
            let toSide = edge.toSide ?? Self.facing(to, from)
            let start = Self.anchor(from, fromSide), end = Self.anchor(to, toSide)
            let reach = min(max(hypot(end.x - start.x, end.y - start.y) / 2, 40), 200)
            let n1 = Self.normal(fromSide), n2 = Self.normal(toSide)
            return EdgeLayout(edge: edge, start: start,
                              c1: CGPoint(x: start.x + n1.x * reach, y: start.y + n1.y * reach),
                              c2: CGPoint(x: end.x + n2.x * reach, y: end.y + n2.y * reach),
                              end: end, fromSide: fromSide, toSide: toSide)
        }
    }

    /// The node under `point` (canvasNodeAt): the topmost card holding it,
    /// else the smallest group, as cards sit over groups.
    func node(at point: CGPoint) -> Node? {
        // Edges included, as core counts them.
        let holding = nodes.filter { node in
            (node.frame.minX...node.frame.maxX).contains(point.x) && (node.frame.minY...node.frame.maxY).contains(point.y)
        }
        if let card = holding.last(where: { !$0.isGroup }) { return card }
        return holding.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The side of `rect` nearest `point`, where an arrow dropped there attaches (nearestSide).
    static func nearestSide(_ rect: CGRect, _ point: CGPoint) -> Side {
        let distances: [(Side, CGFloat)] = [(.top, abs(point.y - rect.minY)), (.right, abs(rect.maxX - point.x)),
                                            (.bottom, abs(rect.maxY - point.y)), (.left, abs(point.x - rect.minX))]
        return distances.reduce(distances[0]) { $1.1 < $0.1 ? $1 : $0 }.0
    }

    /// The ids of the nodes wholly inside `group` (nodesInsideGroup), which a group's drag takes along.
    func ids(inside group: Node) -> [String] {
        nodes.filter { $0.id != group.id && group.frame.contains($0.frame) }.map(\.id)
    }

    /// An arrowhead at `tip`, pointing into the node through `side`.
    static func arrow(at tip: CGPoint, _ side: Side) -> [CGPoint] {
        let n = normal(side), length: CGFloat = 12, half: CGFloat = 6
        let base = CGPoint(x: tip.x + n.x * length, y: tip.y + n.y * length)
        return [tip, CGPoint(x: base.x - n.y * half, y: base.y + n.x * half), CGPoint(x: base.x + n.y * half, y: base.y - n.x * half)]
    }
}
