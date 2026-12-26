import AppKit
import XCTest

/// A saved X post is one closed block on the real app: the caret passes over
/// it, Backspace selects it before it deletes it, a click between two posts
/// makes room, and its menu edits only its words.
final class PostBlockFlowUITests: KoreFlowTestCase {
    func testAPostIsAClosedBlock() {
        let app = launch()
        quickOpen(app, "Posts sample")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        let posts = app.descendants(matching: .any).matching(identifier: "editor.xpost")
        XCTAssertTrue(posts.firstMatch.waitForExistence(timeout: 10), "its posts are drawn")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        let original = text
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()

        // The arrows pass over both posts, and no Markdown shows on the way.
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.downArrow, modifierFlags: [])
        for _ in 0..<3 { editor.typeKey(.downArrow, modifierFlags: []) }
        shot(app, "post-closed")
        editor.typeText("Mark ")
        sleep(1)
        XCTAssertFalse(text.contains("Mark - **") || text.contains("> Mark"), "nothing is typed in a post: \(text.debugDescription)")
        for _ in 0..<5 { editor.typeKey(.delete, modifierFlags: []) }
        XCTAssertEqual(text, original, "the note is as it was")

        // A right click selects the post, Backspace deletes it, Undo brings it back.
        posts.element(boundBy: 1).rightClick()
        shot(app, "post-menu")
        XCTAssertTrue(app.menuItems["Copy text"].firstMatch.waitForExistence(timeout: 5), "the post's own verbs")
        XCTAssertTrue(app.menuItems["Edit text"].firstMatch.exists)
        XCTAssertFalse(app.menuItems["Turn into"].firstMatch.exists, "a post turns into nothing else")
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
        shot(app, "post-selected")
        XCTAssertEqual(posts.element(boundBy: 1).value as? String, "selected", "a right click selects it")
        // Another app in front: the selected post keeps its look.
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        sleep(1)
        shot(app, "post-selected-behind")
        expectSameFill(app, posts, "behind another app")
        app.activate()
        sleep(1)
        editor.typeKey(.delete, modifierFlags: [])
        sleep(1)
        XCTAssertFalse(text.contains("Flow Two"), "Backspace deletes the selected post: \(text.debugDescription)")
        editor.typeKey("z", modifierFlags: .command)
        sleep(1)
        XCTAssertEqual(text, original, "Undo brings it back")

        // Edit text changes the words alone.
        posts.element(boundBy: 0).rightClick()
        app.menuItems["Edit text"].firstMatch.click()
        let words = app.textViews["post-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), "its words are a field")
        words.typeText(" And more.")
        shot(app, "post-words")
        expectSameFill(app, posts, "while its words are open")
        let done = app.buttons["post-words-done"].firstMatch
        XCTAssertTrue(done.exists, "Done closes it")
        done.click()
        sleep(1)
        XCTAssertEqual(text, original.replacingOccurrences(of: "its piece.", with: "its piece. And more."), "only the words changed")
        shot(app, "post-edited")

        // A click between the two posts makes a line there.
        let upper = posts.element(boundBy: 0).frame, lower = posts.element(boundBy: 1).frame
        let window = app.windows.firstMatch.frame
        let spot = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: upper.midX - window.minX, dy: lower.minY - window.minY))
        spot.click()
        editor.typeText("Between them")
        sleep(1)
        XCTAssertTrue(text.contains("more.\n\nBetween them\n- **Flow Two**"), "a line between the posts: \(text.debugDescription)")
        shot(app, "post-between")

        // X's logo on the lower post opens it, in Kore's browser.
        let card = posts.element(boundBy: 1).frame
        let logo = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: card.maxX - 30 - window.minX, dy: card.minY + 34 - window.minY))
        logo.hover()
        sleep(2)
        shot(app, "post-logo")
        logo.click()
        let address = app.textFields["Search or enter address"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the post opens in the browser")
        let opened = expectation(for: NSPredicate(format: "value CONTAINS 'flow_two/status/2001234567890123402'"), evaluatedWith: address)
        wait(for: [opened], timeout: 10)
    }

    /// Both cards are as light in their byline, between the name and the day:
    /// no text highlight shows through the one that is selected.
    private func expectSameFill(_ app: XCUIApplication, _ posts: XCUIElementQuery, _ when: String) {
        let window = app.windows.firstMatch, frame = window.frame
        guard let map = window.screenshot().image.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) }) else { return XCTFail("no picture") }
        let scale = CGFloat(map.pixelsWide) / frame.width
        let light = (0..<2).map { index -> CGFloat in
            let card = posts.element(boundBy: index).frame
            return map.colorAt(x: Int((card.midX - frame.minX) * scale), y: Int((card.minY + 24 - frame.minY) * scale))?
                .usingColorSpace(.sRGB)?.brightnessComponent ?? -1
        }
        XCTAssertGreaterThan(light[0], 0)
        XCTAssertEqual(light[0], light[1], accuracy: 0.02, "no highlight shows through the card \(when)")
    }
}
