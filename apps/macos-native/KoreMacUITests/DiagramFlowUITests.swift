import XCTest

/// A Mermaid diagram and a chart in a note on the real app (Tauri's
/// mermaid-diagram.tsx): each fence draws with Pele, sized to its drawing;
/// a click shows the fence as typed, and the caret leaving draws it again.
final class DiagramFlowUITests: KoreFlowTestCase {
    func testMermaidFencesDrawAndAClickShowsTheirCode() {
        // CI seeds "Diagram flow": a flowchart, a pie chart and a formula (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Diagram flow")

        let editor = app.textViews.firstMatch
        let diagrams = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Mermaid diagram'"))
        XCTAssertTrue(diagrams.firstMatch.waitForExistence(timeout: 20), "the flowchart is drawn")
        // Pele measured it: the line took the drawing's height, not the placeholder's 200.
        let measured = NSPredicate(format: "count == 2")
        wait(for: [expectation(for: measured, evaluatedWith: diagrams)], timeout: 20)
        let flow = diagrams.element(boundBy: 0)
        let settled = expectation(for: NSPredicate { _, _ in abs(flow.frame.height - 200) > 1 && flow.frame.height > 20 }, evaluatedWith: flow)
        wait(for: [settled], timeout: 20)
        print("[e2e] diagram heights: \((0..<diagrams.count).map { diagrams.element(boundBy: $0).frame.height })")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Formula'")).firstMatch.exists, "the formula is drawn")
        sleep(1)
        shot(app, "diagram-drawn")
        XCTAssertGreaterThan(inks(in: flow), 50, "the diagram is painted, not only read out")

        flow.click()
        XCTAssertTrue(waitForCount(diagrams, 1), "the clicked diagram shows its code")
        shot(app, "diagram-code")
        XCTAssertTrue((editor.value as? String ?? "").contains("```mermaid"), "the fence is the note's own text")

        // The caret leaves the fence: the drawing comes back.
        app.typeKey(.upArrow, modifierFlags: .command)
        XCTAssertTrue(waitForCount(diagrams, 2), "the diagram is drawn again")
    }

    /// The dark theme: the drawings take the dark inks (a shot to compare with the light one).
    func testDiagramsDrawInTheDarkTheme() {
        let app = launch(["-kore.mac.theme", "dark"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Diagram flow")
        let diagrams = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Mermaid diagram'"))
        XCTAssertTrue(waitForCount(diagrams, 2), "both diagrams are drawn")
        sleep(2)
        shot(app, "diagram-dark")
    }

    private func waitForCount(_ query: XCUIElementQuery, _ count: Int) -> Bool {
        XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "count == \(count)"), evaluatedWith: query)], timeout: 20) == .completed
    }
}
