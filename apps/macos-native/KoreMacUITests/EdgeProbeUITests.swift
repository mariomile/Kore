import XCTest

/// A probe, never for a version: what moves the page while the edge is pulled.
final class EdgeProbeUITests: KoreFlowTestCase {
    func testWithoutTheCure() { pull(["-KoreEdgeProbe", "-KoreEdgeUncured"], "uncured") }
    func testWithTheCure() { pull(["-KoreEdgeProbe"], "cured") }

    private func pull(_ flags: [String], _ name: String) {
        EdgeProbeUITests.empty()
        let app = launch(flags)
        quickOpen(app, "Placeflow long")
        let text = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Tide line 1 '")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        for _ in 1...8 { app.scrollViews["page.scroll"].firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        sleep(1)
        let window = app.windows.firstMatch, wide = window.frame.width
        for (turn, width) in [780, wide, 780, wide].enumerated() {
            let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.6)).withOffset(CGVector(dx: -1, dy: 0))
            edge.press(forDuration: 0.3, thenDragTo: edge.withOffset(CGVector(dx: width - window.frame.width, dy: 0)), withVelocity: 400, thenHoldForDuration: 0.5)
            sleep(1)
            print("[edge] \(name) \(turn): window \(window.frame.width), page at \(text.frame.minY)")
            shot(app, "edge-\(name)-\(turn)")
        }
        app.terminate()
        let log = (try? String(contentsOfFile: "/tmp/kore-edge.log", encoding: .utf8)) ?? "no log"
        for line in log.split(separator: "\n").prefix(1_200) { print("[edge] \(name) | \(line)") }
    }

    private static func empty() { try? Data().write(to: URL(fileURLWithPath: "/tmp/kore-edge.log")) }
}
