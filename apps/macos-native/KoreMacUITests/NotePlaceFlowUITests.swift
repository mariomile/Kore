import AppKit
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

    /// A click low in a long note and a letter typed there: the page moves for
    /// neither. It did by a screen, with the caret left between two lines and
    /// the letter in a word gone out of sight.
    func testAClickLowInALongNoteLeavesThePageWhereItIs() throws {
        let app = launch()
        open(app, "Placeflow growing", showing: "Swell 1.1")
        let text = editor(app, "Swell 1.1"), page = app.scrollViews["page.scroll"].firstMatch
        for (step, turns) in [6, 5, -3, 8].enumerated() {
            for _ in 1...abs(turns) { page.scroll(byDeltaX: 0, deltaY: turns > 0 ? -700 : 700) }
            let place = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            place.hover()
            sleep(1)
            let start = text.frame.minY, before = page.screenshot(), words = text.value as? String ?? ""
            place.click()
            sleep(1)
            let clicked = try changed(from: before, to: page.screenshot())
            shot(app, "place-click-\(step)")
            app.typeText("d")
            sleep(1)
            let typed = try changed(from: before, to: page.screenshot(), down: 0.45)
            print("[e2e] click \(step) low in a long note: \(clicked) of the page changed, \(typed) over the letter typed, the text at \(text.frame.minY) from \(start)")
            XCTAssertLessThan(clicked, 0.02, "click \(step): the page stays as it was")
            XCTAssertEqual((text.value as? String ?? "").count, words.count + 1, "click \(step): the letter is in")
            XCTAssertLessThan(typed, 0.02, "click \(step): the words over the letter stay")
            XCTAssertEqual(text.frame.minY, start, accuracy: 2, "click \(step): the page had not to go back to the letter")
        }
    }

    // MARK: Steps

    /// How much of a picture is another in the next one, from 0 to 1, as far
    /// `down` as asked.
    private func changed(from old: XCUIScreenshot, to new: XCUIScreenshot, down: Double = 1) throws -> Double {
        let whole = try [old, new].map { try grey($0) }
        XCTAssertEqual(whole[0].count, whole[1].count, "pictures of one size")
        let pictures = whole.map { $0.prefix(Int(Double($0.count) * down)) }
        return Double(zip(pictures[0], pictures[1]).count { abs(Int($0) - Int($1)) > 40 }) / Double(max(pictures[0].count, 1))
    }

    private func grey(_ picture: XCUIScreenshot) throws -> [UInt8] {
        let image = try XCTUnwrap(NSBitmapImageRep(data: picture.pngRepresentation)?.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return context != nil
        }
        XCTAssertTrue(drawn, "the picture is read")
        return pixels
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
