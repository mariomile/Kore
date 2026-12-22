import XCTest

/// Obsidian's task states, comments and footnotes on the real app: a
/// right-click on a box picks its state, a click on an open task closes it;
/// the comment stays out of sight. Shots in light and dark for the look.
final class NoteMarksFlowUITests: KoreFlowTestCase {
    func testABoxsMenuPicksItsStateAndAClickClosesIt() {
        // CI seeds "Marks flow": four tasks in four states, a footnote, a comment (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Marks flow")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "marks")

        // The box is drawn: the editor names it a checkbox, valued by its state.
        let box = app.checkBoxes["Task Write the landing"]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the task's box is on screen")
        XCTAssertEqual(app.checkBoxes["Task Copy reviewed by Giulia"].value as? String, "In progress")
        XCTAssertEqual(app.checkBoxes["Task Launch on Product Hunt"].value as? String, "Cancelled")
        XCTAssertEqual(app.checkBoxes["Task Video demo"].value as? String, "Deferred")
        // Drawn boxes are AX elements without a view: act on their frame.
        point(app, box.frame).rightClick()
        let progress = app.menuItems["In progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "the box offers the states")
        shot(app, "marks-menu")
        progress.click()
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS '- [/] Write the landing'"), evaluatedWith: editor)], timeout: 10)

        // A click on an in-progress box closes it (the caret away, so the box is drawn).
        app.typeKey(.upArrow, modifierFlags: .command)
        XCTAssertTrue(app.checkBoxes["Task Write the landing"].waitForExistence(timeout: 5))
        point(app, app.checkBoxes["Task Write the landing"].frame).click()
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS '- [x] Write the landing'"), evaluatedWith: editor)], timeout: 10)
        XCTAssertTrue((editor.value as? String ?? "").contains("%%ask about the budget%%"), "the comment stays in the file")
    }

    /// Resting the pointer on a footnote's number floats its words beside it.
    func testAFootnotesWordsShowOnHover() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Marks flow")
        let video = app.checkBoxes["Task Video demo"]
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        sleep(1)
        // The number is drawn text without an element of its own: sweep the
        // sentence under the tasks until its card shows.
        let words = app.staticTexts["Decided on the call of the 18th."]
        let box = video.frame
        sweep: for y in [38, 28, 50] as [CGFloat] {
            for x in stride(from: 150 as CGFloat, to: 260, by: 5) {
                point(app, CGRect(x: box.maxX + x, y: box.midY + y, width: 0, height: 0)).hover()
                if words.waitForExistence(timeout: 0.7) { break sweep }
            }
        }
        XCTAssertTrue(words.exists, "the footnote's words float beside its number")
        shot(app, "marks-footnote")
    }

    /// The look is in the shots; what each mark hides is in NoteMarksTests and CalloutTests.
    func testACalloutTitleNestedMarksAndADividerRead() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
            quickOpen(app, "Trip flow")
            wait(for: [expectation(for: NSPredicate(format: "value CONTAINS 'leave early'"), evaluatedWith: app.textViews.firstMatch)], timeout: 10)
            sleep(1)
            shot(app, "trip-\(theme)")
        }
    }

    func testMarksInTheDarkTheme() {
        let app = launch(["-kore.mac.theme", "dark"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Marks flow")
        sleep(2)
        shot(app, "marks-dark")
    }

    /// The middle of `frame` (screen points), as a coordinate in the app.
    private func point(_ app: XCUIApplication, _ frame: CGRect) -> XCUICoordinate {
        let origin = app.windows.firstMatch.frame.origin
        return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
    }
}
