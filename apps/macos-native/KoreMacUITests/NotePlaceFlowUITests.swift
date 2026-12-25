import XCTest

/// A note left and come back to, or shown beside another, is whole: its
/// properties are there with no key typed, and a long one stays at the line
/// being read whatever the page's width.
final class NotePlaceFlowUITests: KoreFlowTestCase {
    func testPropertiesStayThroughBackTabsAndSplits() {
        let app = launch()
        open(app, "Placeflow title", showing: "under a title line")
        expectProperties(app, 1, "opened")
        open(app, "Placeflow plain", showing: "under a drawn name")
        expectProperties(app, 1, "a second note opened")
        menu(app, "Back")
        XCTAssertTrue(editor(app, "under a title line").waitForExistence(timeout: 10))
        expectProperties(app, 1, "Back to the first")
        shot(app, "place-back")
        menu(app, "Forward")
        XCTAssertTrue(editor(app, "under a drawn name").waitForExistence(timeout: 10))
        expectProperties(app, 1, "Forward to the second")

        menu(app, "New Tab")
        open(app, "Placeflow title", showing: "under a title line")
        menu(app, "Show Previous Tab")
        XCTAssertTrue(editor(app, "under a drawn name").waitForExistence(timeout: 10))
        expectProperties(app, 1, "back on the first tab")

        menu(app, "Split Right")
        pickInPane(app, "Placeflow title")
        XCTAssertTrue(editor(app, "under a title line").waitForExistence(timeout: 20))
        expectProperties(app, 2, "both halves of a split")
        shot(app, "place-split")
        editor(app, "under a drawn name").click()
        expectProperties(app, 2, "the other half clicked")
    }

    func testALongNoteStaysAtItsLineWhateverThePagesWidth() {
        let app = launch()
        open(app, "Placeflow long", showing: "Tide line 1 ")
        let text = editor(app, "Tide line 1 ")
        // A little at a time, as a reader does: every line above is laid out.
        for _ in 1...8 { app.scrollViews["page.scroll"].firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        sleep(1)
        let start = text.frame.minY
        XCTAssertLessThan(start, -1_000, "scrolled down the note")
        shot(app, "place-long-start")
        for step in ["hidden", "shown"] {
            menu(app, "Toggle Sidebar")
            sleep(1)
            print("[e2e] long note, sidebar \(step): \(text.frame.minY) from \(start)")
            XCTAssertEqual(text.frame.minY, start, accuracy: 2, "the sidebar \(step): the page stays where it was")
        }
        // Half as wide, the lines wrap again and the text above gets longer.
        menu(app, "Split Right")
        sleep(1)
        print("[e2e] long note in a split: \(text.frame)")
        XCTAssertLessThan(text.frame.minY, start / 2, "in a split the page goes on from its line, not from the top")
        shot(app, "place-long-split")
        // The new pane, on the right, by its own button.
        let close = app.buttons.matching(NSPredicate(format: "label == 'Close pane'"))
        XCTAssertEqual(close.count, 2, "each half has its button")
        close.element(boundBy: close.element(boundBy: 0).frame.minX > close.element(boundBy: 1).frame.minX ? 0 : 1).click()
        sleep(1)
        XCTAssertEqual(text.frame.minY, start, accuracy: 4, "whole again, it is back at its line")
        shot(app, "place-long-back")
        // The middle of what is in sight: the text's own middle is far below.
        app.scrollViews["page.scroll"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        app.typeKey(.downArrow, modifierFlags: .command)
        sleep(1)
        shot(app, "place-long-end")
    }

    /// The page's own width follows the pointer here, many steps in one pull:
    /// neither the sidebar nor a split does that.
    func testALongNoteStaysAtItsLineWhileTheWindowsEdgeIsPulled() {
        let app = launch()
        open(app, "Placeflow long", showing: "Tide line 1 ")
        for _ in 1...8 { app.scrollViews["page.scroll"].firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        sleep(1)
        shot(app, "place-edge-start")
        expectPlaceKept(app, "one page")
        menu(app, "Split Right")
        sleep(1)
        expectPlaceKept(app, "in a split")
        shot(app, "place-edge-split")
    }

    /// Narrower and back to the same width, twice: the text above is as long
    /// as it was, so the page is where it was only if its line was kept.
    private func expectPlaceKept(_ app: XCUIApplication, _ step: String) {
        let window = app.windows.firstMatch, text = editor(app, "Tide line 1 ")
        let wide = window.frame.width, start = text.frame.minY
        for turn in 1...2 {
            pullEdge(of: window, to: 780)
            print("[e2e] window's edge, \(step), \(turn): \(wide) to \(window.frame.width), page at \(text.frame.minY) from \(start)")
            XCTAssertLessThan(window.frame.width, wide - 100, "the window is narrower")
            XCTAssertLessThan(text.frame.minY, start - 100, "\(step): narrower, the text above is longer and the page goes down with it")
            shot(app, "place-edge-narrow-\(step.filter(\.isLetter))-\(turn)")
            pullEdge(of: window, to: wide)
            print("[e2e] window's edge, \(step), \(turn), back: \(window.frame.width), page at \(text.frame.minY)")
            XCTAssertEqual(window.frame.width, wide, accuracy: 2, "the window is as wide as before")
            XCTAssertEqual(text.frame.minY, start, accuracy: 30, "\(step): the page is back at its line")
        }
    }

    // MARK: Steps

    private func pullEdge(of window: XCUIElement, to width: CGFloat) {
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.6)).withOffset(CGVector(dx: -1, dy: 0))
        let there = edge.withOffset(CGVector(dx: width - window.frame.width, dy: 0))
        edge.press(forDuration: 0.3, thenDragTo: there, withVelocity: 400, thenHoldForDuration: 0.5)
        sleep(1)
    }

    private func editor(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
    }

    private func open(_ app: XCUIApplication, _ name: String, showing words: String) {
        quickOpen(app, name)
        XCTAssertTrue(editor(app, words).waitForExistence(timeout: 30), "\(name) opens")
    }

    private func pickInPane(_ app: XCUIApplication, _ name: String) {
        let launcher = app.textFields.matching(NSPredicate(format: "label == 'Open in this pane' OR placeholderValue BEGINSWITH 'Open a note'")).firstMatch
        XCTAssertTrue(launcher.waitForExistence(timeout: 10), "the split shows its launcher")
        launcher.click()
        launcher.typeText(name)
        sleep(1)
        launcher.typeText("\r")
    }

    private func expectProperties(_ app: XCUIApplication, _ count: Int, _ step: String) {
        let panels = app.buttons.matching(NSPredicate(format: "label == 'Hide properties'"))
        let shown = expectation(for: NSPredicate { _, _ in panels.count == count }, evaluatedWith: nil)
        wait(for: [shown], timeout: 8)
        print("[e2e] properties, \(step): \(panels.count) panels")
    }
}
