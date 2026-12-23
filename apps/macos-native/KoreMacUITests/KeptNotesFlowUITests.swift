import XCTest

/// Starting out, and getting something back: the first page, a note's
/// versions, a note edited on two devices at once, Recently deleted.
final class KeptNotesFlowUITests: KoreFlowTestCase {
    private var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    /// The app with no vault to open; `lost` is where the last one was.
    private func launchWithoutVault(lost: String? = nil, theme: String) -> XCUIApplication {
        let app = XCUIApplication()
        // An argument stands over the stored setting: a run on a Mac with a
        // vault of its own does not open it.
        app.launchArguments = ["-kore.mac.vaultPath", lost ?? "/nowhere/Studio Notes", "-ApplePersistenceIgnoreState", "YES", "-kore.mac.theme", theme]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens")
        return app
    }

    func testALostVaultIsNamedAndCanBeFound() {
        for theme in ["light", "dark"] {
            let app = launchWithoutVault(theme: theme)
            XCTAssertTrue(named(app, "“Studio Notes” isn’t where it was").waitForExistence(timeout: 15), "the page says which vault is gone")
            XCTAssertTrue(element(app, "vault.open").exists, "and offers to find it")
            shot(app, "first-lost-\(theme)")
            app.terminate()
        }
    }

    func testVersionsStartFromTheNoteAsItIsNow() {
        for theme in ["light", "dark"] {
            let app = launch(["-KoreDemoVersions", "-kore.mac.theme", theme])
            quickOpen(app, "Page key flow")
            menu(app, "Version History")
            XCTAssertTrue(app.staticTexts["Versions"].firstMatch.waitForExistence(timeout: 15), "the versions are beside the note")
            XCTAssertTrue(named(app, "Restore this version").waitForExistence(timeout: 10), "an earlier one can be restored")
            shot(app, "versions-\(theme)")
            let now = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now, '")).firstMatch
            XCTAssertTrue(now.exists, "the note as it is now heads the list")
            now.click()
            XCTAssertTrue(named(app, "Restore this version").waitForNonExistence(timeout: 5), "there is nothing to restore on Now")
            shot(app, "versions-now-\(theme)")
            named(app, "Close").click()
            XCTAssertTrue(app.staticTexts["Versions"].firstMatch.waitForNonExistence(timeout: 5), "Close goes back to the note")
            app.terminate()
        }
    }

    func testOneChoiceSettlesEveryPlaceAndUndoBringsThemBack() throws {
        let file = vault.appending(path: "Conflict flow.md")
        let before = try String(contentsOf: file, encoding: .utf8)
        func waitForFile(_ want: (String) -> Bool) -> Bool {
            for _ in 0..<40 {
                if let text = try? String(contentsOf: file, encoding: .utf8), want(text) { return true }
                usleep(250_000)
            }
            return false
        }
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Conflict flow")
            let second = element(app, "conflict-keep-theirs")
            XCTAssertTrue(second.waitForExistence(timeout: 15), "the note asks which version to keep")
            shot(app, "conflict-\(theme)")
            second.click()
            XCTAssertTrue(waitForFile { !$0.contains("<<<<<<<") && $0.contains("January 14") && !$0.contains("January 12") }, "the second version is in the file, without markers")
            XCTAssertTrue(second.waitForNonExistence(timeout: 5), "the note is open to write again")
            shot(app, "conflict-kept-\(theme)")
            element(app, "notice.undo").click()
            XCTAssertTrue(waitForFile { $0 == before }, "Undo puts both versions back")
            XCTAssertTrue(second.waitForExistence(timeout: 5), "and asks again")
            app.terminate()
        }
    }

    func testRecentlyDeletedByDay() {
        for theme in ["light", "dark"] {
            let app = launch(["-KoreDemoVersions", "-kore.mac.theme", theme])
            let trash = element(app, "sidebar.trash")
            XCTAssertTrue(trash.waitForExistence(timeout: 30), "the vault footer has the trash button")
            trash.click()
            XCTAssertTrue(named(app, "Restore Old roadmap").waitForExistence(timeout: 15), "every note has its Restore")
            shot(app, "deleted-\(theme)")
            app.terminate()
        }
    }
}
