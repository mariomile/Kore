import CoreGraphics
import Foundation

/// The light edits Kore makes to a `.canvas` file (core's canvas/edit.ts):
/// place a node, retext a card or relabel a group, colour a node or an
/// edge, shape a text card, add cards, connect two nodes, remove nodes and
/// edges. They change the file's own JSON, so every key Kore doesn't know
/// survives the write and the file stays Obsidian's. An edit naming a node
/// the file no longer has does nothing.
enum CanvasEdit {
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

    /// Obsidian's canvas grid: positions and sizes snap to it.
    static let grid: CGFloat = 20
    /// The smallest card a resize leaves (CANVAS_MIN_SIZE).
    static let minSize: CGFloat = 60

    static func snap(_ value: CGFloat) -> CGFloat { (value / grid).rounded() * grid }

    /// 16 hex digits, the length Obsidian writes.
    static func newId() -> String {
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Centred on `center`, on the grid, then stepped down until it covers no card (canvasFreeSpot).
    static func freeSpot(center: CGPoint, size: CGSize, avoiding cards: [CGRect]) -> CGRect {
        var rect = CGRect(x: snap(center.x - size.width / 2), y: snap(center.y - size.height / 2), width: size.width, height: size.height)
        var step = 0
        while step < 100, cards.contains(where: { $0.intersects(rect) }) {
            rect.origin.y += grid * 2
            step += 1
        }
        return rect
    }

    // MARK: Edits

    struct NotCanvas: Error {}

    /// The file's bytes with `change` made, or nil when it changes nothing.
    /// Empty text is an empty board, as it reads. Keys are sorted, so an edit
    /// touches its own lines and not the order of the whole file.
    static func apply(_ change: (inout [String: Any]) -> Void, to data: Data) throws -> Data? {
        let blank = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let object: Any = try blank ? [String: Any]() : JSONSerialization.jsonObject(with: data)
        guard let source = object as? [String: Any] else { throw NotCanvas() }
        var root = source
        change(&root)
        guard !(root as NSDictionary).isEqual(to: source) else { return nil }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
    }

    static func place(_ root: inout [String: Any], _ rects: [String: CGRect]) {
        update(&root, "nodes") { node in
            guard let id = node["id"] as? String, let rect = rects[id] else { return }
            node["x"] = Int(rect.minX.rounded()); node["y"] = Int(rect.minY.rounded())
            node["width"] = Int(rect.width.rounded()); node["height"] = Int(rect.height.rounded())
        }
    }

    static func add(_ root: inout [String: Any], id: String, rect: CGRect, card: NewCard) {
        var node: [String: Any] = ["id": id, "x": Int(rect.minX), "y": Int(rect.minY), "width": Int(rect.width), "height": Int(rect.height)]
        switch card {
        case .file(let path): node["type"] = "file"; node["file"] = path
        case .text: node["type"] = "text"; node["text"] = ""
        case .group: node["type"] = "group"; node["label"] = "Group"
        }
        root["nodes"] = (root["nodes"] as? [Any] ?? []) + [node]
    }

    /// A text card's text, or a group's label.
    static func setText(_ root: inout [String: Any], id: String, text: String) {
        update(&root, "nodes") { node in
            guard node["id"] as? String == id else { return }
            switch node["type"] as? String {
            case "group": node["label"] = text
            case "text": node["text"] = text
            default: break
            }
        }
    }

    /// A node's or an edge's colour: a preset `"1"`–`"6"`, or nil to clear it.
    static func color(_ root: inout [String: Any], id: String, color: String?) {
        for key in ["nodes", "edges"] {
            update(&root, key) { item in
                guard item["id"] as? String == id else { return }
                item["color"] = color
            }
        }
    }

    /// A text card's shape; nil puts back the rounded rectangle. Other style
    /// attributes (border, alignment) are the plugin's and stay.
    static func shape(_ root: inout [String: Any], id: String, shape: CanvasDocument.Shape?) {
        update(&root, "nodes") { node in
            guard node["id"] as? String == id, node["type"] as? String == "text" else { return }
            var style = node["styleAttributes"] as? [String: Any] ?? [:]
            style["shape"] = shape?.rawValue
            node["styleAttributes"] = style
        }
    }

    /// Nodes or edges, by id; a removed node takes its edges with it.
    static func remove(_ root: inout [String: Any], ids: Set<String>) {
        func kept(_ item: Any, _ keys: [String]) -> Bool {
            guard let item = item as? [String: Any] else { return true }
            return !keys.contains { (item[$0] as? String).map(ids.contains) ?? false }
        }
        if let nodes = root["nodes"] as? [Any] { root["nodes"] = nodes.filter { kept($0, ["id"]) } }
        if let edges = root["edges"] as? [Any] { root["edges"] = edges.filter { kept($0, ["id", "fromNode", "toNode"]) } }
    }

    /// An arrow from one node's side to another's.
    static func connect(_ root: inout [String: Any], id: String, from: String, fromSide: CanvasDocument.Side,
                        to: String, toSide: CanvasDocument.Side) {
        let ids = Set((root["nodes"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["id"] as? String })
        guard ids.contains(from), ids.contains(to) else { return }
        let edge: [String: Any] = ["id": id, "fromNode": from, "fromSide": fromSide.rawValue, "toNode": to, "toSide": toSide.rawValue]
        root["edges"] = (root["edges"] as? [Any] ?? []) + [edge]
    }

    /// Runs `change` on every object in `root[key]`; non-objects are kept as they are.
    private static func update(_ root: inout [String: Any], _ key: String, _ change: (inout [String: Any]) -> Void) {
        guard let items = root[key] as? [Any] else { return }
        root[key] = items.map { item -> Any in
            guard var object = item as? [String: Any] else { return item }
            change(&object)
            return object
        }
    }
}
