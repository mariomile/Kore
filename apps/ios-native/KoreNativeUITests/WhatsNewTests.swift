import XCTest

/// What's new: after an update a toast names the headline change and opens
/// a page for each new thing; Settings, About Kore opens the same sheet.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/WhatsNewTests
final class WhatsNewTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    /// Release notes of three versions, with a picture for each highlight
    /// but one: the app reads them in place of its own.
    private func releaseNotes() throws -> String {
        let home = FileManager.default.temporaryDirectory.appending(path: "release-notes")
        for (file, tone) in [("0.0.4/find-a-note", UIColor.systemTeal), ("0.0.4/drop-a-tab", .systemOrange), ("0.0.3/quieter-chat", .systemPink)] {
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 358, height: 376)).jpegData(withCompressionQuality: 0.8) { context in
                tone.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 358, height: 376))
            }
            for scheme in ["light", "dark"] {
                let url = home.appending(path: "WhatsNew/\(file)-\(scheme).jpg")
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try picture.write(to: url)
            }
        }
        try """
        ## 0.0.4 (2026-12-02)

        ### New
        - **[Search] Find a note:** search says where each note lives, and opens it in its folder.
        - **[SplitRight] Drop a tab:** drag it onto a pane.
        - **[Bot] No picture yet:** told on the last page.

        ### Fixed
        - The cursor no longer jumps.

        ## 0.0.3 (2026-12-01)

        ### New
        - **[Chat] Quieter chat:** choose which models the menu shows.

        ## 0.0.2 (2026-11-30)

        ### Fixed
        - A date reads as you wrote it.
        """.write(to: home.appending(path: "CHANGELOG.md"), atomically: true, encoding: .utf8)
        return home.path
    }

    /// The toast after an update leads to a page for each new thing, also of
    /// the version that was skipped, then to all the rest.
    func testUpdateToastOpensWhatsNewOnTheNewReleases() throws {
        continueAfterFailure = false
        // The last launch ran 0.0.2: this one is an update.
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreAnnounceUpdate", "-kore.whatsNew.lastSeenVersion", "0.0.2", "-kore.whatsNew.unreadSince", "0.0.2", "-KoreReleaseNotes", try releaseNotes(),
                               "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        let open = app.buttons["update-toast-whats-new"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the update toast shows")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Kore updated to'")).firstMatch.exists)
        shot("whats-new-toast")
        open.tap()

        expectPage("Find a note", "the newest version's first highlight leads")
        Thread.sleep(forTimeInterval: 0.6)
        shot("whats-new-page")
        app.swipeLeft()
        expectPage("Drop a tab", "a swipe turns the page")
        XCTAssertTrue(page("Find a note").waitForNonExistence(timeout: 3), "one page at a time")
        let next = app.buttons["whats-new-next"].firstMatch
        XCTAssertEqual(next.label, "Next")
        next.tap()
        expectPage("Quieter chat", "Next goes on to the version that was skipped")
        next.tap()
        expectPage("Everything else", "the last page")
        expectPage("No picture yet", "holds what has no picture")
        expectPage("The cursor no longer jumps.", "and the fixes")
        XCTAssertEqual(page("The cursor no longer jumps.").frame.minX, page("Everything else").frame.minX, accuracy: 2, "short lines start under the title")
        XCTAssertEqual(next.label, "Got it")
        Thread.sleep(forTimeInterval: 0.6)
        shot("whats-new-everything-else")

        app.buttons["Earlier versions"].firstMatch.tap()
        expectPage("A date reads as you wrote it.", "the versions before are read as text")
        Thread.sleep(forTimeInterval: 0.6)
        shot("whats-new-earlier")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 3), "× closes the sheet from there too")
    }

    /// Words on the page in front; the others are hidden from accessibility.
    private func page(_ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func expectPage(_ words: String, _ why: String) {
        XCTAssertTrue(page(words).waitForExistence(timeout: 5), why)
    }
}
