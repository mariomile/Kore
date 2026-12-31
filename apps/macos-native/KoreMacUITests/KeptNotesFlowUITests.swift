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
        app.launchArguments = ["-kore.mac.vaultPath.test-build", lost ?? "/nowhere/Studio Notes", "-ApplePersistenceIgnoreState", "YES", "-kore.mac.theme", theme] + Self.knownWindow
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
            let app = launch(["-KoreDemoVersions", "YES", "-kore.mac.theme", theme])
            quickOpen(app, "Page key flow")
            menu(app, "Version History")
            XCTAssertTrue(named(app, "Versions").waitForExistence(timeout: 15), "the versions are at the foot of the note")
            XCTAssertTrue(named(app, "Restore this version").waitForExistence(timeout: 10), "an earlier one can be restored")
            shot(app, "versions-\(theme)")
            let ribbon = app.descendants(matching: .any).matching(identifier: "versions.ribbon").firstMatch, pill = element(app, "versions.pill"), newest = pill.label
            ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.7)).click(forDuration: 0.1, thenDragTo: ribbon.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.7)))
            XCTAssertNotEqual(pill.label, newest, "a drag along the ribbon goes to an earlier one")
            shot(app, "versions-dragged-\(theme)")
            app.typeKey(.end, modifierFlags: [])
            XCTAssertTrue(named(app, "Restore this version").waitForNonExistence(timeout: 5), "there is nothing to restore on Now")
            shot(app, "versions-now-\(theme)")
            named(app, "Close").click()
            XCTAssertTrue(named(app, "Versions").waitForNonExistence(timeout: 5), "Close goes back to the note")
            app.terminate()
        }
    }

    private func waitForFile(_ name: String = "Conflict flow.md", in place: URL? = nil, _ want: (String) -> Bool) -> Bool {
        for _ in 0..<40 {
            if let text = try? String(contentsOf: (place ?? vault).appending(path: name), encoding: .utf8), want(text) { return true }
            usleep(250_000)
        }
        return false
    }

    func testOneChoiceSettlesEveryPlaceAndUndoBringsThemBack() throws {
        let file = vault.appending(path: "Conflict flow.md")
        let before = try String(contentsOf: file, encoding: .utf8)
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

    /// The three ways back after an answer: ⌘Z, Undo after more words, Undo
    /// once the note's tab is closed. Each leaves the note once, never twice.
    func testAnAnswerIsTakenBackFromAnywhere() throws {
        let file = vault.appending(path: "Conflict flow.md")
        let before = try String(contentsOf: file, encoding: .utf8)
        addTeardownBlock { try? before.write(to: file, atomically: true, encoding: .utf8) }
        let app = launch()
        quickOpen(app, "Conflict flow")
        let first = element(app, "conflict-keep-ours")
        XCTAssertTrue(first.waitForExistence(timeout: 15), "the note asks which version to keep")
        first.click()
        XCTAssertTrue(waitForFile { !$0.contains("<<<<<<<") }, "the answer is in the file")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitForFile { $0 == before }, "⌘Z takes the answer back")

        XCTAssertTrue(first.waitForExistence(timeout: 5), "and the note asks again")
        first.click()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5), "the note is open to write again")
        // ⌘Z left the caret where it was, at the note's start: the words go at its end.
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("Qz")
        element(app, "notice.undo").click()
        XCTAssertTrue(waitForFile { $0.contains("January 14") && $0.contains("Qz") && $0.components(separatedBy: "# Conflict flow").count == 2 },
                      "Undo brings both versions back once, with the words written since")

        XCTAssertTrue(first.waitForExistence(timeout: 5), "and the note asks again")
        first.click()
        XCTAssertTrue(waitForFile { !$0.contains("<<<<<<<") }, "the answer is in the file")
        menu(app, "Today")
        element(app, "notice.undo").click()
        XCTAssertTrue(waitForFile { $0.contains("<<<<<<<") && $0.contains("January 14") }, "Undo works with the note closed")
        app.terminate()
    }

    func testADayAsksToo() {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"
        let name = "daily/\(stamp.string(from: Date())).md"
        // Written by ci/seed-flows.py: a flow reads a vault, it can't write one.
        let days = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_DAY_VAULT"] ?? "")
        let app = launch(vault: "KORE_UITEST_DAY_VAULT")
        let second = element(app, "conflict-keep-theirs")
        XCTAssertTrue(second.waitForExistence(timeout: 15), "the day asks which version to keep")
        shot(app, "conflict-day")
        second.click()
        XCTAssertTrue(waitForFile(name, in: days) { $0 == "Morning walk.\n\nWrite to Ada.\n" }, "the second version is in the day's file")
        app.terminate()
    }

    func testRecentlyDeletedByDay() {
        for theme in ["light", "dark"] {
            let app = launch(["-KoreDemoVersions", "YES", "-kore.mac.theme", theme])
            let trash = element(app, "sidebar.trash")
            XCTAssertTrue(trash.waitForExistence(timeout: 30), "the vault footer has the trash button")
            trash.click()
            XCTAssertTrue(named(app, "Restore Old roadmap").waitForExistence(timeout: 15), "every note has its Restore")
            shot(app, "deleted-\(theme)")
            app.terminate()
        }
    }
}
