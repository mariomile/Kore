import XCTest
@testable import Kore_Native

/// The board's edits as Tauri's core makes them (canvas/edit.test.ts): they
/// change the file's own JSON, so keys Kore doesn't know survive.
final class CanvasEditTests: XCTestCase {
    private func board() -> [String: Any] {
        ["nodes": [
            ["id": "a", "type": "text", "text": "A", "x": 0, "y": 0, "width": 200, "height": 100,
             "styleAttributes": ["border": "dashed"], "plugin": "kept"],
            ["id": "b", "type": "file", "file": "B.md", "x": 400, "y": 0, "width": 200, "height": 100],
            ["id": "g", "type": "group", "label": "Old", "x": -40, "y": -40, "width": 700, "height": 200],
         ],
         "edges": [["id": "e", "fromNode": "a", "toNode": "b"]],
         "pluginKey": true]
    }

    private func node(_ root: [String: Any], _ id: String) -> [String: Any]? {
        (root["nodes"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }

    func testRemovingANodeTakesItsArrowsAndKeepsUnknownKeys() {
        var root = board()
        CanvasEdit.remove(&root, ids: ["b"])
        XCTAssertNil(node(root, "b"))
        XCTAssertEqual((root["edges"] as? [Any])?.count, 0, "the arrow into b goes with it")
        XCTAssertEqual(node(root, "a")?["plugin"] as? String, "kept")
        XCTAssertEqual(root["pluginKey"] as? Bool, true)
    }

    func testColourShapeResizeAndNameWriteTheirKeys() {
        var root = board()
        CanvasEdit.color(&root, id: "a", color: "4")
        CanvasEdit.color(&root, id: "e", color: "2")
        CanvasEdit.shape(&root, id: "a", shape: .diamond)
        CanvasEdit.shape(&root, id: "b", shape: .pill)
        CanvasEdit.place(&root, ["a": CGRect(x: 20, y: 40, width: 260, height: 140)])
        CanvasEdit.setText(&root, id: "g", text: "Launch plan")
        let style = node(root, "a")?["styleAttributes"] as? [String: Any]
        XCTAssertEqual(style?["shape"] as? String, "diamond")
        XCTAssertEqual(style?["border"] as? String, "dashed", "the plugin's other style attributes stay")
        XCTAssertNil(node(root, "b")?["styleAttributes"], "only a text card takes a shape")
        XCTAssertEqual(node(root, "a")?["color"] as? String, "4")
        XCTAssertEqual((root["edges"] as? [[String: Any]])?.first?["color"] as? String, "2", "an arrow takes a colour too")
        XCTAssertEqual(node(root, "a")?["width"] as? Int, 260)
        XCTAssertEqual(node(root, "g")?["label"] as? String, "Launch plan")
        CanvasEdit.color(&root, id: "a", color: nil)
        CanvasEdit.shape(&root, id: "a", shape: nil)
        XCTAssertNil(node(root, "a")?["color"], "No color clears the key")
        XCTAssertNil((node(root, "a")?["styleAttributes"] as? [String: Any])?["shape"], "Rectangle clears the shape")
    }

    func testAnArrowDroppedOnACardJoinsTheNearestSide() throws {
        var root = board()
        CanvasEdit.connect(&root, id: "n", from: "b", fromSide: .bottom, to: "a", toSide: .top)
        CanvasEdit.connect(&root, id: "x", from: "b", fromSide: .bottom, to: "gone", toSide: .top)
        let data = try JSONSerialization.data(withJSONObject: root)
        let document = try CanvasDocument.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(document.edges.map(\.id), ["e", "n"], "an arrow to a missing node is not drawn")
        XCTAssertEqual(document.node(at: CGPoint(x: 100, y: 50))?.id, "a", "a card wins over the group behind it")
        XCTAssertEqual(document.node(at: CGPoint(x: 300, y: 120))?.id, "g")
        XCTAssertEqual(CanvasDocument.nearestSide(CGRect(x: 0, y: 0, width: 200, height: 100), CGPoint(x: 190, y: 50)), .right)
        XCTAssertEqual(document.nodes.first { $0.id == "g" }.map(document.ids(inside:)), ["a", "b"])
    }

    func testAnEditThatChangesNothingWritesNothing() throws {
        let data = try JSONSerialization.data(withJSONObject: board())
        XCTAssertNil(try CanvasEdit.apply({ CanvasEdit.setText(&$0, id: "gone", text: "x") }, to: data), "no write, no undo step")
        let edit = { (root: inout [String: Any]) in CanvasEdit.color(&root, id: "a", color: "4") }
        XCTAssertEqual(try CanvasEdit.apply(edit, to: data), try CanvasEdit.apply(edit, to: data), "keys keep one order")
        let added = try CanvasEdit.apply({ CanvasEdit.add(&$0, id: "n", rect: CGRect(x: 0, y: 0, width: 60, height: 60), card: .text) }, to: Data())
        XCTAssertNotNil(added, "an empty file is an empty board, and takes a card")
        XCTAssertThrowsError(try CanvasEdit.apply(edit, to: Data("[]".utf8)))
    }

    func testZoomingHoldsThePointUnderThePointer() {
        let view = CanvasViewport(zoom: 0.9, offset: CGSize(width: 40, height: -20)), at = CGPoint(x: 300, y: 200)
        let held = view.canvas(at), after = view.zoomed(by: 1.5, about: at).screen(held)
        XCTAssertEqual(after.x, at.x, accuracy: 0.01)
        XCTAssertEqual(after.y, at.y, accuracy: 0.01)
    }

    func testATextCardReadsItsShape() throws {
        let source = #"{"nodes":[{"id":"t","type":"text","text":"Hi","x":0,"y":0,"width":100,"height":80,"styleAttributes":{"shape":"parallelogram"}},{"id":"u","type":"text","text":"","x":0,"y":0,"width":100,"height":80,"styleAttributes":{"shape":"star"}}]}"#
        let document = try CanvasDocument.parse(source)
        XCTAssertEqual(document.nodes.map(\.shape), [.parallelogram, nil], "a shape Kore doesn't draw is the rectangle")
    }
}
