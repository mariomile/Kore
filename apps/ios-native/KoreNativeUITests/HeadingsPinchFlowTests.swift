import XCTest

/// Two fingers on an open note: its headings, one of them opens the note
/// there; a note with none closes with the pinch, as any page does.
final class HeadingsPinchFlowTests: KoreFlowTestCase {
    private var headings: XCUIElement { app.descendants(matching: .any).matching(identifier: "note-headings").firstMatch }
    private func row(_ name: String) -> XCUIElement { app.buttons.matching(identifier: "note-heading-row").matching(NSPredicate(format: "label == %@", name)).firstMatch }

    private func openNote(_ name: String) throws {
        try open("open?path=\(name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name).md")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 8), "\(name) opens")
        Thread.sleep(forTimeInterval: 1)
    }

    func testAPinchShowsTheHeadingsAndATapOpensTheNoteThere() throws {
        let filler = String(repeating: "Waking earlier did not help. It only moved the noise somewhere else, so I went back to the list. ", count: 5)
        let names = ["Why the first hour matters", "What I tried", "The rule of three", "When it breaks and how the week goes on after that without starting over", "What changed at work", "Next month"]
        try write("# Slow mornings\n\nA few notes on starting the day on purpose.\n\n" + names.map { "## \($0)\n\n\(filler)\n\n- Phone in the kitchen\n- Coffee before any screen\n\n" }.joined(), to: "Slow mornings.md")
        launch(theme: scheme)
        try openNote("Slow mornings")
        shot("headings-0")
        app.textViews.firstMatch.pinch(withScale: 0.35, velocity: -1.2)
        XCTAssertTrue(headings.waitForExistence(timeout: 4), "the note is its headings")
        XCTAssertTrue(names.allSatisfy { row($0).exists })
        shot("headings-1")
        row("What changed at work").tap()
        XCTAssertTrue(headings.waitForNonExistence(timeout: 4), "the note is back")
        shot("headings-2")

        app.textViews.firstMatch.pinch(withScale: 0.35, velocity: -1.2)
        XCTAssertTrue(headings.waitForExistence(timeout: 4))
        headings.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(headings.waitForNonExistence(timeout: 4), "spread fingers open it too")
        XCTAssertTrue(app.textViews.firstMatch.exists, "the note stays open")
    }

    func testAPinchWhileWritingShowsTheHeadingsToo() throws {
        let words = String(repeating: "Words to read under it. ", count: 12)
        try write("# Field guide\n\n" + (1...4).map { "## Part \($0)\n\n\(words)\n\n" }.joined(), to: "Field guide.md")
        launch(theme: scheme)
        try openNote("Field guide")
        app.textViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the note is being written")
        app.textViews.firstMatch.pinch(withScale: 0.35, velocity: -1.2)
        XCTAssertTrue(headings.waitForExistence(timeout: 4), "the note is its headings")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(headings.exists, "and they stay once the keyboard is gone")
        XCTAssertTrue((1...4).allSatisfy { row("Part \($0)").exists })
        shot("headings-writing")
    }

    func testANoteWithNoHeadingsClosesWithThePinch() throws {
        try write("# Only a title\n\nAnd a few words under it.\n", to: "Only a title.md")
        launch(theme: scheme)
        try openNote("Only a title")
        app.textViews.firstMatch.pinch(withScale: 0.35, velocity: -1.2)
        XCTAssertFalse(headings.waitForExistence(timeout: 1.5))
        wait("the page closed") { !self.app.textViews.firstMatch.isHittable }
    }
}
