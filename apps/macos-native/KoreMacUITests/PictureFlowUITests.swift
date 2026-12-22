import XCTest

/// Pictures, links and the outline on the real app (Mario 2026-12-18: the
/// picture was no solid block, `![[…]]` showed raw, no outline, links plain).
/// CI seeds "Pictures flow.md": two pictures on one line, a named link, two
/// sections (macos-native-proto.yml).
final class PictureFlowUITests: KoreFlowTestCase {
    private func openNote(_ app: XCUIApplication) {
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        sleep(2)
        app.typeKey("o", modifierFlags: .command)
        let field = app.textFields["Search notes, or > for commands…"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Quick Open shows")
        field.click()
        field.typeText("Pictures flow")
        sleep(2)
        field.typeText("\r")
        sleep(2)
    }

    func testBothPicturesDrawAsBlocksAndReturnOpensOne() {
        let app = launch()
        openNote(app)
        let pictures = app.descendants(matching: .any).matching(identifier: "editor.picture")
        let drawn = pictures.firstMatch.waitForExistence(timeout: 20)
        shot(app, "pictures-note")
        if !drawn { print("[e2e] pictures note editor: \((app.textViews.firstMatch.value as? String ?? "none").prefix(300))") }
        XCTAssertTrue(drawn, "the note's pictures are drawn")
        XCTAssertEqual(pictures.count, 2, "both pictures of the line draw, none as raw `![[…]]`")
        let first = pictures.element(boundBy: 0), second = pictures.element(boundBy: 1)
        print("[e2e] pictures \(first.frame) \(second.frame)")
        XCTAssertGreaterThan(first.frame.height, 40, "a picture takes its own height")
        XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY, "the second sits under the first")
        let editor = app.textViews.firstMatch
        XCTAssertFalse((editor.value as? String ?? "").isEmpty, "the note has its text")

        // A click selects the picture whole (the accent ring); Return opens it large.
        // Drawn, not a view: the click goes to its place in the text view.
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let selected = expectation(for: NSPredicate(format: "value == 'selected'"), evaluatedWith: pictures.element(boundBy: 0))
        wait(for: [selected], timeout: 5)
        shot(app, "pictures-selected")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["attachments/flow-a.png"].firstMatch.waitForExistence(timeout: 10), "Return opens the picture's page")
        // The note's page is gone: Return opened, it did not split the line (PictureBlocksTests checks the text).
        XCTAssertFalse(pictures.firstMatch.exists, "the picture's page replaced the note")
        shot(app, "pictures-opened")
    }

    func testTheOutlineRailListsTheSections() {
        let app = launch()
        openNote(app)
        let rail = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Note outline'")).firstMatch
        let shown = rail.waitForExistence(timeout: 20)
        shot(app, "outline-rail")
        XCTAssertTrue(shown, "the note's outline shows on the pane's edge")
        print("[e2e] outline \(rail.frame) window \(app.windows.firstMatch.frame)")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(rail.frame.minX, window.maxX - 80, "on the right edge")
        XCTAssertLessThan(abs(rail.frame.midY - window.midY), window.height * 0.25, "centred on the pane, not at the top")
        rest(on: rail)
        let section = app.buttons["Second section"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 5), "pointing at it opens the card with every section, as words")
        shot(app, "outline-open")
        section.click()
    }
}
