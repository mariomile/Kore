import XCTest

/// The UX audit's fixes (Kore Native UX pass, 2026-12-20) on the real app:
/// the palette reads an X post as its words (A1), an empty week's note says
/// so and offers today (A10), the Reopen pill goes at the first key (A6).
/// CI seeds "Audit post.md" and this week's note (macos-native-proto.yml).
final class AuditFlowUITests: KoreFlowTestCase {
    /// ⌘K on a note holding an X post: the preview shows the post's words
    /// and author, never the snapshot comment's JSON.
    func testThePalettePreviewReadsAPostAsWords() {
        let app = launch()
        menu(app, "Quick Open…")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Quick Open shows")
        field.click()
        field.typeText("Audit post")
        let words = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Auditflow words' OR label CONTAINS 'Auditflow words'")).firstMatch
        let shown = words.waitForExistence(timeout: 10)
        shot(app, "audit-palette-post")
        let raw = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'snapshot' OR label CONTAINS 'snapshot' OR value CONTAINS '<!--' OR label CONTAINS '<!--'"))
        print("[e2e] palette preview words \(shown), raw \(raw.count)")
        XCTAssertTrue(shown, "the post's words show in the preview")
        XCTAssertEqual(raw.count, 0, "no snapshot JSON or comment in the preview")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// This week's note with nothing in it: the words say so and Write today
    /// opens today's page.
    func testAnEmptyWeekOffersToday() {
        let app = launch()
        let week = Calendar(identifier: .iso8601).dateComponents([.yearForWeekOfYear, .weekOfYear], from: .now)
        quickOpen(app, String(format: "%04d-W%02d", week.yearForWeekOfYear ?? 0, week.weekOfYear ?? 0))
        let write = element(app, "week.writeToday")
        let offered = write.waitForExistence(timeout: 15)
        shot(app, "audit-empty-week")
        XCTAssertTrue(offered, "an empty week's note offers Write today")
        XCTAssertTrue(app.staticTexts["Nothing written in this week’s note yet"].exists, "the empty week says so in words")
        write.click()
        XCTAssertTrue(element(app, "onThisDay.toggle").waitForExistence(timeout: 15) || app.textViews.firstMatch.waitForExistence(timeout: 5),
                      "Write today opens today's page")
        XCTAssertFalse(write.exists, "the week's page is gone")
    }

    /// A tab closed: Reopen shows over the page, and the next key sends it away.
    func testTheReopenPillGoesAtTheFirstKey() {
        let app = launch()
        // The tab strip's own buttons: menu shortcuts don't reliably reach
        // the app on the runner, and Close's menu title follows the tab.
        let new = element(app, "tabs.new")
        XCTAssertTrue(new.waitForExistence(timeout: 10), "the strip has New tab")
        new.click()
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item")
        let last = tabs.element(boundBy: tabs.count - 1)
        XCTAssertTrue(last.waitForExistence(timeout: 5), "the new tab shows")
        last.hover()
        let close = last.buttons["Close tab"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the new tab has Close")
        close.click()
        shot(app, "audit-reopen-pill")
        // The pill reads "Closed <page>"; its button is labelled Reopen tab.
        let reopen = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Reopen tab' OR label BEGINSWITH 'Closed ' OR value BEGINSWITH 'Closed '")).firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 3), "Reopen shows after a tab closes")
        app.typeKey(.escape, modifierFlags: [])
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: reopen)
        // Well before its four seconds run out.
        wait(for: [gone], timeout: 2)
    }
}
