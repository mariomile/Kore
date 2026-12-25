import XCTest

/// A probe, never for a version: what moves the page while the edge is pulled.
final class EdgeProbeUITests: KoreFlowTestCase {
    private struct Grip { let side: CGFloat, inset: CGFloat }

    func testWithoutTheCure() { pull(["-KoreEdgeProbe", "-KoreEdgeUncured"], "uncured") }
    func testWithTheCure() { pull(["-KoreEdgeProbe"], "cured") }

    private func pull(_ flags: [String], _ name: String) {
        let app = launch(flags)
        quickOpen(app, "Placeflow long")
        let text = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Tide line 1 '")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        for _ in 1...8 { app.scrollViews["page.scroll"].firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        sleep(1)
        let window = app.windows.firstMatch
        print("[edge] \(name) start: window \(window.frame)")
        guard let grip = grip(in: app, window, name) else { return XCTFail("no edge of the window can be pulled") }
        try? Data().write(to: URL(fileURLWithPath: "/tmp/kore-edge.log"))
        let wide = window.frame.width
        for (turn, width) in [780, wide, 780, wide].enumerated() {
            move(grip, of: window, to: width)
            print("[edge] \(name) \(turn): window \(window.frame.width), page at \(text.frame.minY)")
            shot(app, "edge-\(name)-\(turn)")
        }
        app.terminate()
        let log = (try? String(contentsOfFile: "/tmp/kore-edge.log", encoding: .utf8)) ?? "no log"
        for line in log.split(separator: "\n").prefix(1_200) { print("[edge] \(name) | \(line)") }
    }

    /// The first grip that moves the edge; the window is as wide as before after it.
    private func grip(in app: XCUIApplication, _ window: XCUIElement, _ name: String) -> Grip? {
        for moved in [false, true] {
            if moved {
                let bar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0)).withOffset(CGVector(dx: 0, dy: 6))
                bar.press(forDuration: 0.3, thenDragTo: bar.withOffset(CGVector(dx: -120, dy: 0)), withVelocity: 400, thenHoldForDuration: 0.3)
                print("[edge] \(name) moved by its bar: \(window.frame)")
            }
            for side in [CGFloat(1), 0] {
                for inset in [CGFloat(0), 1, 2, 3, 4] {
                    let grip = Grip(side: side, inset: inset), before = window.frame.width
                    move(grip, of: window, to: before - 60)
                    let after = window.frame.width
                    print("[edge] \(name) side \(side) inset \(inset): \(before) to \(after)")
                    guard after < before - 20 else { continue }
                    move(grip, of: window, to: before)
                    print("[edge] \(name) and back: \(window.frame)")
                    return grip
                }
            }
        }
        return nil
    }

    private func move(_ grip: Grip, of window: XCUIElement, to width: CGFloat) {
        let inward: CGFloat = grip.side == 1 ? -1 : 1
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: grip.side, dy: 0.6)).withOffset(CGVector(dx: inward * grip.inset, dy: 0))
        let there = edge.withOffset(CGVector(dx: inward * (window.frame.width - width), dy: 0))
        edge.press(forDuration: 0.3, thenDragTo: there, withVelocity: 400, thenHoldForDuration: 0.5)
        sleep(1)
    }
}
