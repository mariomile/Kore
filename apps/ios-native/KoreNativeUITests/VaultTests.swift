import XCTest

/// Vaults: first run, iCloud Drive, switching, new vault, GitHub, delete
/// (bench/screenshots/v20-vault-*). Each test needs a fresh install, so
/// ci/flows.sh runs them one at a time with the app uninstalled in between.
/// `KORE_GITHUB` is a stand-in for api.github.com: bench/sync/mock-remote.py.
final class VaultTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Stands in for iCloud Drive's Kore folder: Atlas, with a note not
    /// downloaded yet, and Zeta, with one note.
    private func makeICloud() throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KoreICloud-\(UUID().uuidString)")
        for (path, text) in ["Atlas/Welcome.md": "# Welcome\n", "Atlas/.Launch plan.md.icloud": "", "Zeta/Only note.md": "# Only note\n"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return root.path
    }

    private func launch(_ extra: [String] = []) {
        var args = ["-list.openOnFolders", "NO", "-editor.textSize", "17"]
        if let github = env["KORE_GITHUB"] { args += ["-KoreGitHubAPI", github] }
        app.launchArguments = args + extra
        app.launch()
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v20-vault-\(tag)-\(scheme).png"))
    }

    private func wait(_ element: XCUIElement, _ what: String, _ seconds: Double = 15) {
        if !element.waitForExistence(timeout: seconds) { shot("failed-\(what.prefix(20))") }
        XCTAssertTrue(element.exists, "expected \(what)")
    }

    private var daily: XCUIElement { app.buttons["Daily"].firstMatch }

    private func text(containing words: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func openSettings() {
        wait(app.buttons["Settings"].firstMatch, "the gear")
        app.buttons["Settings"].firstMatch.tap()
        p(1)
    }

    /// Settings is a pushed page: back until the Daily gear shows.
    private func closeSettings() {
        // Back also opens a menu, so it isn't always listed as a plain button.
        let back = app.descendants(matching: .any).matching(identifier: "back-history")
        for _ in 0..<4 where !app.buttons["Settings"].firstMatch.isHittable {
            back.allElementsBoundByIndex.last { $0.isHittable }?.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        p(1)
    }

    /// The Vault page, through the card on Settings.
    private func openVaultPage() {
        openSettings()
        let card = app.buttons["vault-card"].firstMatch
        wait(card, "the vault card")
        card.tap()
        wait(app.navigationBars["Vault"], "the Vault page")
        p(0.8)
    }

    private func openSwitcher() {
        app.buttons["vault-row"].firstMatch.tap()
        wait(app.navigationBars["Vaults"], "the Vaults screen")
        p(1.2)
    }

    private func type(_ words: String, in field: XCUIElement, replacing: Bool = false) {
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) { field.tap() }
        p(0.5)
        if replacing, let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(words)
    }

    // MARK: First run on iCloud, switching, remembered across launches

    func testICloudFirstRun() throws {
        let icloud = try ["-KoreICloudRoot", makeICloud()]
        launch(icloud)
        wait(text(containing: "We found your notes in iCloud Drive"), "onboarding")
        wait(app.buttons["Atlas"], "the iCloud vault Atlas")
        wait(app.buttons["Zeta"], "the iCloud vault Zeta")
        p(1)
        shot("onboarding")

        app.buttons["Atlas"].tap()
        wait(daily, "the app on Atlas")
        p(2)
        shot("daily")

        openSettings()
        let card = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Atlas' AND label CONTAINS 'iCloud Drive'")).firstMatch
        wait(card, "the card: Atlas, notes, iCloud Drive")
        shot("settings-card")

        card.tap()
        wait(app.navigationBars["Vault"], "the Vault page")
        p(1)
        shot("vault-page")
        wait(app.staticTexts["icloud-status"].firstMatch.exists ? app.staticTexts["icloud-status"].firstMatch : text(containing: "Downloading 1 note"), "the pending note from iCloud")

        openSwitcher()
        XCTAssertTrue(app.buttons["Atlas"].firstMatch.exists, "Atlas listed")
        XCTAssertTrue(app.buttons["Zeta"].firstMatch.exists, "Zeta listed")
        shot("switcher")

        // A new vault on this device.
        app.buttons["new-vault"].firstMatch.tap()
        let name = app.textFields["Name"]
        wait(name, "the name field")
        app.buttons["This iPhone"].firstMatch.tap()
        type("Scratch", in: name, replacing: true)
        p(0.6)
        shot("new-vault")
        app.buttons["Create vault"].firstMatch.tap()
        wait(daily, "the app on Scratch")
        p(2)
        openSettings()
        wait(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Scratch' AND label CONTAINS 'on this iPhone'")).firstMatch, "the card: Scratch, on this iPhone")
        shot("settings-card-scratch")
        closeSettings()
        shot("daily-scratch")

        // Back to Zeta through the switcher: the store reloads cleanly.
        openVaultPage()
        openSwitcher()
        shot("switcher-scratch")
        app.buttons["Zeta"].firstMatch.tap()
        wait(daily, "the app on Zeta")
        p(2)
        openSettings()
        wait(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Zeta' AND label CONTAINS '1 note'")).firstMatch, "the card: Zeta, 1 note")
        closeSettings()

        // Remembered across launches.
        app.terminate()
        launch(icloud)
        wait(daily, "the app, with no first run")
        XCTAssertFalse(text(containing: "Welcome to Kore").exists, "no onboarding on the second launch")
        p(2)
        openSettings()
        wait(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Zeta' AND label CONTAINS 'iCloud Drive'")).firstMatch, "Zeta remembered, in iCloud Drive")
        shot("settings-card-relaunch")
    }

    // MARK: The launch argument skips first run

    func testLaunchPathSkipsOnboarding() throws {
        let vault = try XCTUnwrap(env["KORE_VAULT"], "KORE_VAULT")
        launch(["-KoreVaultPath", vault])
        wait(daily, "the app on the launch-path vault")
        XCTAssertFalse(text(containing: "Welcome to Kore").exists)
        openVaultPage()
        shot("vault-page-path")
        openSwitcher()
        shot("switcher-path")
    }

    // MARK: This device only, then delete

    func testDeviceOnlyThenDelete() {
        launch()
        wait(text(containing: "Welcome to Kore"), "onboarding")
        shot("first-run")
        app.buttons["Create vault"].tap()
        wait(daily, "the app on this device")
        p(2)
        openVaultPage()
        shot("vault-page-device")
        app.buttons["delete-vault"].firstMatch.tap()
        let field = app.textFields["Vault name"]
        wait(field, "the confirm field")
        XCTAssertFalse(app.buttons["confirm-delete-vault"].firstMatch.isEnabled, "delete waits for the name")
        type("Notes", in: field)
        p(0.5)
        shot("delete")
        app.buttons["confirm-delete-vault"].firstMatch.tap()
        wait(text(containing: "Welcome to Kore"), "first run again after the delete")
        p(1)
        shot("onboarding-after-delete")
    }

    // MARK: Open a vault from GitHub

    /// The first run's "Open from GitHub" sheet, on its repository field.
    private func openGitHubSheet() -> XCUIElement {
        launch()
        wait(text(containing: "Welcome to Kore"), "onboarding")
        app.buttons["Open from GitHub"].tap()
        let repo = app.textFields["Repository"]
        wait(repo, "the repository field")
        return repo
    }

    func testAWrongGitHubTokenSaysSo() {
        let repo = openGitHubSheet()
        type("kore/atlas", in: repo)
        type("nope", in: app.secureTextFields["Token"])
        p(0.5)
        shot("github")
        app.buttons["Open"].firstMatch.tap()
        wait(text(containing: "didn’t accept that token"), "the token error")
        shot("github-error")
    }

    func testOpenFromGitHub() {
        let repo = openGitHubSheet()

        // A public repository asks first.
        type("open/notes", in: repo)
        type("ghp_mocktoken", in: app.secureTextFields["Token"])
        app.buttons["Open"].firstMatch.tap()
        wait(app.buttons["Open anyway"], "the public repository question")
        shot("github-public")

        // The private repository opens.
        repo.tap()
        repo.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        repo.typeText("kore/atlas")
        app.buttons["Open"].firstMatch.tap()
        // The app is there under the first run all along: the sheet leaving says the vault is open.
        XCTAssertTrue(repo.waitForNonExistence(timeout: 30), "the sheet closes once the vault is downloaded")
        wait(daily, "the app on the downloaded vault")
        // iOS asked "Save Password?" about five seconds after the sheet left, over the gear.
        p(10)
        shot("github-daily")
        openSettings()
        wait(app.buttons.containing(NSPredicate(format: "label CONTAINS 'atlas' AND label CONTAINS 'on this iPhone'")).firstMatch, "the card: atlas, on this iPhone")
        shot("github-opened")
    }

    // MARK: EXPERIMENT: does iOS ask "Save Password?" after each way out of the sheet

    private enum Exit: String { case opens, close, swipe }

    /// Red when iOS asked, green when it did not within 15 seconds.
    private func secretSheet(_ mode: String, _ exit: Exit) {
        launch(["-secretCure", mode])
        wait(text(containing: "Welcome to Kore"), "onboarding")
        app.buttons["Open from GitHub"].tap()
        let repo = app.textFields["Repository"]
        wait(repo, "the repository field")
        type("kore/atlas", in: repo)
        type("ghp_mocktoken", in: app.secureTextFields["Token"])
        shot("secret-\(mode)-\(exit)-typed")
        switch exit {
        case .opens: app.buttons["Open"].firstMatch.tap()
        case .close: app.buttons["Close"].firstMatch.tap()
        case .swipe:
            let bar = app.navigationBars["Open from GitHub"].firstMatch
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
        XCTAssertTrue(repo.waitForNonExistence(timeout: 30), "the sheet closes")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(15)
        var asked = false
        while !asked, Date() < deadline {
            asked = app.buttons["Not Now"].exists || springboard.buttons["Not Now"].exists
            if !asked { p(0.5) }
        }
        shot("secret-\(mode)-\(exit)-after")
        XCTAssertFalse(asked, "iOS asked to save: \(mode), \(exit)")
    }

    func testSecret01NowOpens() { secretSheet("now", .opens) }
    func testSecret02BlankOpens() { secretSheet("blank", .opens) }
    func testSecret03WindowOpens() { secretSheet("window", .opens) }
    func testSecret04DisappearOpens() { secretSheet("disappear", .opens) }
    func testSecret05NowClose() { secretSheet("now", .close) }
    func testSecret06WindowClose() { secretSheet("window", .close) }
    func testSecret07DisappearClose() { secretSheet("disappear", .close) }
    func testSecret08NowSwipe() { secretSheet("now", .swipe) }
    func testSecret09WindowSwipe() { secretSheet("window", .swipe) }
    func testSecret10DisappearSwipe() { secretSheet("disappear", .swipe) }
}
