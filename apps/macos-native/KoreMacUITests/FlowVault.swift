import XCTest

/// What the flows that check the vault's files share: the runner reads the
/// vault (ci/seed-flows.py writes it) and waits for what the app wrote there.
extension KoreFlowTestCase {
    /// The folder a variable of ci/seed-flows.py names.
    func flowRoot(_ name: String = "KORE_UITEST_VAULT") -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment[name] ?? "/nowhere", isDirectory: true)
    }

    /// The launch arguments that pair the vault of `variable` with the test Kore
    /// Cloud at `url` (ci/flow-cloud.py), as the Mac that set it up; `key` names it.
    func cloudArguments(_ url: String, key: String, vault variable: String = "KORE_UITEST_VAULT") -> [String] {
        ["-KoreDemoKoreCloudURL", url, "-KoreDemoKoreCloudKey", key, "-KoreDemoKoreCloudOwner", "YES",
         "-cloud.vault.test-build", flowRoot(variable).standardizedFileURL.path]
    }

    /// `daily/2026-12-25.md`, by this Mac's clock.
    var todayPath: String {
        "daily/\(ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])).md"
    }

    /// A note's text on disk, empty when there is none.
    func noteText(_ path: String, in root: URL? = nil) -> String {
        (try? String(contentsOf: (root ?? flowRoot()).appending(path: path), encoding: .utf8)) ?? ""
    }

    /// Asks until it is so, or `seconds` have passed.
    func comesTrue(within seconds: TimeInterval = 15, _ check: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !check() {
            guard Date() < end else { return false }
            usleep(250_000)
        }
        return true
    }

    /// The first element that holds `words`, whatever kind it is.
    func holding(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR title CONTAINS %@", words, words, words)).firstMatch
    }

    /// What the page itself calls `name`: the sidebar lists notes and pages by the
    /// same names, and the strip above has a Back and a tab of its own.
    func onPage(_ app: XCUIApplication, _ name: String) -> XCUIElement? {
        let corner = element(app, "sidebar.resize").frame.origin
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@ OR value == %@", name, name, name))
            .allElementsBoundByIndex.first { $0.frame.minX > corner.x && $0.frame.minY > corner.y }
    }

    /// Settings, on the page called `page`.
    func openSettings(_ app: XCUIApplication, page: String) {
        menu(app, "Settings…")
        let row = named(app, page)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Settings has \(page)")
        row.click()
        sleep(1)
    }

    /// Right-clicks a folder of the sidebar and picks `command`.
    func folderMenu(_ app: XCUIApplication, _ folder: String, _ command: String) {
        let row = element(app, "sidebar.folder.\(folder)")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists \(folder)")
        revealInSidebar(app, row)
        row.rightClick()
        let item = app.menuItems[command].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(folder)'s menu has \(command)")
        item.click()
    }

    /// Writes `name` in the dialog that asks for one, over what is there.
    func answerDialog(_ app: XCUIApplication, _ name: String) {
        let field = element(app, "kore.dialog").textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a dialog asks for the name")
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name + "\r")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the dialog closes")
    }
}
