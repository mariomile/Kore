import XCTest
@testable import Kore_Native

/// [DEBUG-syn30] How long a formula's card takes to report its height, and
/// whether a card closed just before, or a window with no scene, changes that.
@MainActor
final class WebCardProbeTests: XCTestCase {
    private func opened(_ content: String, scene: Bool) throws -> EditorHarness {
        let h = EditorHarness("x")
        if scene {
            h.window.windowScene = try EditorHarness.scene()
            h.window.makeKeyAndVisible()
        }
        try content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        return h
    }

    private func closedDiagram(scene: Bool) throws {
        let h = try opened("```Mermaid\ngraph TD\n```\n\nlast", scene: scene)
        EditorHarness.spin(0.05)
        h.tearDown()
    }

    /// Milliseconds to the first height, nil when it never came in `limit` seconds.
    private func formula(_ name: String, scene: Bool, limit: Double = 40) throws -> Int? {
        let h = try opened("intro\n\n```math\nx^2 + \(Int.random(in: 1...999_999))\n```\n\nend\n", scene: scene)
        defer { h.tearDown() }
        h.caret(0)
        let offset = (h.text as NSString).range(of: "```math").location
        let key = try XCTUnwrap((h.view.textStorage.attribute(.koreBlock, at: offset, effectiveRange: nil) as? EmbedBlock)?.web?.key)
        let began = Date()
        var asked = 5.0
        while WebEmbeds.heights[key] == nil, Date().timeIntervalSince(began) < limit {
            EditorHarness.spin(0.05)
            if Date().timeIntervalSince(began) > asked {
                asked += 10
                let cards = h.view.subviews.compactMap { $0 as? WebCard }
                print("[DEBUG-syn30] \(name) waiting, cards=\(cards.count)")
                cards.forEach { $0.probe() }
            }
        }
        let took = WebEmbeds.heights[key].map { _ in Int(Date().timeIntervalSince(began) * 1000) }
        print("[DEBUG-syn30] RESULT \(name) \(took.map { "\($0) ms" } ?? "NEVER") height=\(WebEmbeds.heights[key] ?? 0)")
        fflush(stdout)
        return took
    }

    private func check(_ took: Int?) { XCTAssertLessThan(took ?? .max, 10_000) }

    func testA_formulaAlone() throws { check(try formula("A-alone", scene: false)) }
    func testB_afterAClosedDiagram() throws { try closedDiagram(scene: false); check(try formula("B-after", scene: false)) }
    func testC_afterAClosedDiagramOnScreen() throws { try closedDiagram(scene: true); check(try formula("C-after-scene", scene: true)) }
    func testD_formulaAloneOnScreen() throws { check(try formula("D-alone-scene", scene: true)) }
    func testE_longAfterAClosedDiagram() throws { try closedDiagram(scene: false); EditorHarness.spin(20); check(try formula("E-20s-after", scene: false)) }
    func testF_longAfterAClosedDiagramOnScreen() throws { try closedDiagram(scene: true); EditorHarness.spin(20); check(try formula("F-20s-after-scene", scene: true)) }

    func testG_manyTimes() throws {
        for scene in [false, true] {
            for _ in 0..<8 {
                try closedDiagram(scene: scene)
                check(try formula(scene ? "G-many-scene" : "G-many", scene: scene, limit: 20))
            }
        }
    }
}
