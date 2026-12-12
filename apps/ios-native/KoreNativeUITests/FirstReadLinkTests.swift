import XCTest

/// Tauri #968 by hand, on a vault large enough that its first read takes
/// seconds: a link tapped during the read opens the note named after it
/// (found on disk) and never makes an empty copy of a name it can't settle.
/// The vault needs Start.md with `[[growth retention 19999]]` and
/// `[[Brand New Idea]]` on its first line, Knowledge/Growth Retention 19999.md
/// and enough other notes (100k) that the list takes several seconds.
///
///     KORE_BIG_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/FirstReadLinkTests
final class FirstReadLinkTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    /// A point on the first line of Start's body, `x` points from the left.
    private func bodyLine(_ x: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 196))
    }

    func testLinksDuringTheFirstRead() throws {
        let vault = try XCTUnwrap(env["KORE_BIG_VAULT"], "KORE_BIG_VAULT names the vault")
        let copy = URL(fileURLWithPath: vault).appendingPathComponent("notes/Brand New Idea.md")
        try? FileManager.default.removeItem(at: copy)
        app.launchArguments = ["-KoreVaultPath", vault, "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        app.open(URL(string: "korenative://open?path=Start.md")!)
        Thread.sleep(forTimeInterval: 1.5)

        // A name no file carries: nothing is created while the vault is read.
        bodyLine(330).tap()
        let notice = app.staticTexts["Kore is still preparing your notes. Try “Brand New Idea” again in a moment."]
        XCTAssertTrue(notice.waitForExistence(timeout: 3), "a miss during the first read says to try again")
        shot("v313-first-read-notice")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "no empty copy was made")

        // A title-cased file in another folder: found on disk and opened.
        bodyLine(150).tap()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Growth Retention 19999", "Growth Retention 19999")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 4), "the link opened Knowledge/Growth Retention 19999.md")
        shot("v313-first-read-open")
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(fileURLWithPath: vault).appendingPathComponent("notes/growth retention 19999.md").path))
    }

    /// Tauri #975: a search typed during the first read says "No matches yet"
    /// with the progress under it while the keyboard is up, and the pill
    /// above the tab bar steps aside; once the read ends it is "No matches".
    func testSearchDuringTheFirstRead() throws {
        let vault = try XCTUnwrap(env["KORE_BIG_VAULT"], "KORE_BIG_VAULT names the vault")
        app.launchArguments = ["-KoreVaultPath", vault, "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        app.open(URL(string: "korenative://all")!)
        // Typed before the read gets going, so the read is still running.
        let search = app.buttons["Search notes"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        app.typeText("zq")
        let yet = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No matches yet")).firstMatch
        XCTAssertTrue(yet.waitForExistence(timeout: 10), "a miss during the read is not final")
        let label = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Preparing notes")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 2), "the progress sits under the message while typing")
        let pill = app.descendants(matching: .any)["first-read-pill"]
        XCTAssertFalse(pill.exists, "the pill is hidden while the keyboard is up")
        shot("v313-first-read-search")

        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS %@", "No matches", "yet")).firstMatch.waitForExistence(timeout: 30), "after the read the miss is final")
        XCTAssertFalse(label.exists)
    }
}
