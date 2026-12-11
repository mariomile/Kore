import XCTest
@testable import Kore_Native

final class CanvasFileTests: XCTestCase {
    private let source = """
    {"nodes":[
    {"id":"g1","type":"group","x":-40,"y":-60,"width":760,"height":420,"label":"Launch","color":"5"},
    {"id":"t1","type":"text","x":0,"y":0,"width":300,"height":160,"text":"# Goal"},
    {"id":"f1","type":"file","x":380,"y":0,"width":300,"height":220,"file":"Atlas.md","subpath":"#Plan"},
    {"id":"l1","type":"link","x":0,"y":220,"width":300,"height":80,"url":"https://jsoncanvas.org"},
    {"id":"bad","type":"text","x":0,"y":0,"width":0,"height":10},
    {"id":"odd","type":"shape","x":0,"y":0,"width":10,"height":10},
    {"id":"t2","type":"text","x":420,"y":480,"width":260,"height":100,"text":"Retro","color":"4"}
    ],"edges":[
    {"id":"e1","fromNode":"t1","fromSide":"right","toNode":"f1","toSide":"left","label":"owns"},
    {"id":"e2","fromNode":"f1","toNode":"t2","color":"1","fromEnd":"arrow","toEnd":"none"},
    {"id":"e3","fromNode":"f1","toNode":"gone"}
    ]}
    """

    func testParsesNodesAndEdgesLeniently() throws {
        let canvas = try CanvasDocument.parse(source)
        XCTAssertEqual(canvas.nodes.map(\.id), ["g1", "t1", "f1", "l1", "t2"])
        XCTAssertEqual(canvas.nodes[2].kind, .file("Atlas.md", subpath: "Plan"))
        XCTAssertEqual(canvas.nodes[0].kind, .group(label: "Launch"))
        XCTAssertEqual(canvas.edges.map(\.id), ["e1", "e2"])
        XCTAssertTrue(canvas.edges[0].toArrow)
        XCTAssertFalse(canvas.edges[0].fromArrow)
        XCTAssertTrue(canvas.edges[1].fromArrow)
        XCTAssertFalse(canvas.edges[1].toArrow)
        XCTAssertEqual(canvas.bounds, CGRect(x: -40, y: -60, width: 760, height: 640))
    }

    func testEdgesFaceEachOtherWhenNoSideIsNamed() throws {
        let layouts = try CanvasDocument.parse(source).edgeLayouts
        XCTAssertEqual(layouts.count, 2)
        XCTAssertEqual(layouts[1].fromSide, .bottom)
        XCTAssertEqual(layouts[1].toSide, .top)
        XCTAssertEqual(layouts[1].start, CGPoint(x: 530, y: 220))
        XCTAssertEqual(layouts[1].end, CGPoint(x: 550, y: 480))
    }

    func testEmptyAndBrokenFiles() {
        XCTAssertEqual(try CanvasDocument.parse("  ").nodes, [])
        XCTAssertThrowsError(try CanvasDocument.parse("[1, 2]"))
        XCTAssertThrowsError(try CanvasDocument.parse("{nope"))
        XCTAssertTrue(CanvasDocument.isCanvas("Boards/Plan.CANVAS"))
        XCTAssertEqual(CanvasDocument.displayName("Boards/Launch plan.canvas"), "Launch plan")
    }
}
