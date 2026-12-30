import XCTest

/// The ribbon under an earlier version: a finger along it takes the note back
/// and forth, and what it stops on can be restored.
final class VersionRibbonFlowTests: KoreFlowTestCase {
    private let text = "# Garden plan\n\nTomatoes go by the south wall this year.\n\n- [ ] Buy the stakes\n- [ ] Turn the soil\n\nThe beans can wait for May.\n"

    func testAFingerGoesThroughTheVersions() throws {
        try write(text, to: "Garden plan.md")
        launch(["-KoreDemoVersions"], theme: scheme)
        try open("open?path=Garden%20plan.md")
        tap(app.buttons["Note actions"].firstMatch)
        tap(app.buttons["Version history"].firstMatch)
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Claude'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8), "the version Claude wrote")
        first.tap()
        let ribbon = app.descendants(matching: .any)["versions.ribbon"].firstMatch, restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(ribbon.waitForExistence(timeout: 5), "the ribbon is under the version")
        sleep(1)
        shot("ribbon-0")
        let picked = try XCTUnwrap(ribbon.value as? String)
        XCTAssertTrue(picked.contains("Claude"), "it stands on the one opened: \(picked)")
        let from = ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.75))
        from.press(forDuration: 0.05, thenDragTo: ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.75)), withVelocity: 120, thenHoldForDuration: 0.3)
        let oldest = try XCTUnwrap(ribbon.value as? String)
        XCTAssertTrue(oldest != "Now" && !oldest.contains("Claude"), "it lands on an older one: \(oldest)")
        shot("ribbon-1")
        XCTAssertEqual(read("Garden plan.md"), text, "going through them changes nothing")
        ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.75)).tap()
        XCTAssertEqual(ribbon.value as? String, "Now", "a tap picks one")
        XCTAssertFalse(restore.isEnabled, "nothing to restore on the note as it is now")
        shot("ribbon-2")
        ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.75)).tap()
        tap(restore)
        wait("the first draft is the note's again") { read("Garden plan.md").map { $0.hasPrefix("# Garden plan") && !$0.contains("beans") } == true }
    }
}
