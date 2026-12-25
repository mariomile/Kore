import XCTest

/// What's new after an update that skipped a version: a page for each new
/// thing with a picture, all the rest on the last one, the versions before
/// behind the menu. The release notes are ci/seed-flows.py's.
final class WhatsNewFlowUITests: KoreFlowTestCase {
    func testWhatsNewShowsEachNewThingOnItsPage() {
        for theme in ["light", "dark"] {
            let notes = ProcessInfo.processInfo.environment["KORE_UITEST_RELEASES"] ?? ""
            let app = launch(["-KoreReleaseNotes", notes, "-KoreAnnounceUpdate", "YES", "-kore.whatsNew.lastSeenVersion", "0.2.0", "-kore.whatsNew.unreadSince", "0.2.0", "-kore.mac.theme", theme])
            menu(app, "What’s New in Kore")
            expectPage(app, "Find in the note", "the newest version's first highlight leads")
            sleep(1)
            shot(app, "whats-new-\(theme)")
            app.typeKey(.rightArrow, modifierFlags: [])
            expectPage(app, "Drop a tab", "→ turns the page")
            XCTAssertTrue(page(app, "Find in the note").waitForNonExistence(timeout: 5), "one page at a time")
            app.buttons["Next"].firstMatch.click()
            expectPage(app, "Quieter chat", "then the version that was skipped")
            app.buttons["Page 4 of 4"].firstMatch.click()
            expectPage(app, "Everything else", "the last page")
            expectPage(app, "No picture yet", "holds what has no picture")
            expectPage(app, "The cursor no longer jumps.", "and the fixes")
            XCTAssertEqual(page(app, "The cursor no longer jumps.").frame.minX, page(app, "Everything else").frame.minX, accuracy: 2, "short lines start under the title")
            sleep(1)
            shot(app, "whats-new-everything-else-\(theme)")
            app.typeKey(.leftArrow, modifierFlags: [])
            expectPage(app, "Quieter chat", "← goes back")

            pick(app, "Kore 0.2.0", from: element(app, "whats-new.earlier"))
            expectPage(app, "What changed", "an earlier version is read as text")
            sleep(1)
            shot(app, "whats-new-earlier-\(theme)")
            app.typeKey(.rightArrow, modifierFlags: .option)
            expectPage(app, "Find in the note", "⌥→ goes back to the news")
            app.typeKey(.leftArrow, modifierFlags: .option)
            expectPage(app, "What changed", "⌥← reads the version before")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(app.buttons["Got it"].firstMatch.waitForNonExistence(timeout: 5), "Return closes it")
            app.terminate()
        }
    }

    /// Words on the page in front; the others are hidden from accessibility.
    /// Any element, as in `named`: `staticTexts` never finds a heading.
    private func page(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@ OR value CONTAINS %@", words, words, words)).firstMatch
    }

    private func expectPage(_ app: XCUIApplication, _ words: String, _ why: String) {
        XCTAssertTrue(page(app, words).waitForExistence(timeout: 10), why)
    }
}
