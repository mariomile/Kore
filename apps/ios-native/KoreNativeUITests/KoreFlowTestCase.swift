import XCTest

/// A flow with a new, empty vault of its own, gone when it ends. Screenshots go to `$KORE_SHOTS/<name>-<light|dark>.png`.
class KoreFlowTestCase: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// Its name is also the key the test Kore Cloud knows it by.
    private lazy var own = FileManager.default.temporaryDirectory.appendingPathComponent("\(vaultName)-\(UUID().uuidString)")
    var vaultName: String { "flow" }
    /// Overridden by a flow that reads a vault made for it (ci/flows.sh).
    var vault: URL { own }
    var env: [String: String] { ProcessInfo.processInfo.environment }
    var scheme: String { env["KORE_SCHEME"] ?? "light" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if (testRun?.failureCount ?? 0) > 0 { shot("failed-\(name.filter(\.isLetter).suffix(40))") }
        app.terminate()
        try? FileManager.default.removeItem(at: own)
    }

    /// `theme` nil leaves the look the app remembers.
    func launch(_ extra: [String] = [], theme: String?) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-editor.textSize", "17"] + extra
        if let theme { app.launchArguments += ["-appearance.theme", theme] }
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25), "Kore opens on the vault")
    }

    func write(_ text: String, to path: String) throws {
        let file = vault.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func read(_ path: String) -> String? { try? String(contentsOf: vault.appendingPathComponent(path), encoding: .utf8) }

    func open(_ link: String) throws { app.open(try XCTUnwrap(URL(string: "korenative://" + link))) }

    func shot(_ tag: String) {
        Thread.sleep(forTimeInterval: 0.6)
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func wait(_ what: String, _ seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        let end = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < end { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    /// Settings, then its page `title`.
    func openSettings(_ title: String) throws {
        try open("settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8), "Settings")
        tap(app.buttons[title].firstMatch)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
    }

    /// Taps `element` once it is clear of the screen's bottom edge.
    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 4)
        app.reveal(element)
        XCTAssertTrue(element.exists, "\(element) is on the page", file: file, line: line)
        element.tap()
    }

    /// The switch of a settings row: the row is one element, the switch inside takes the tap.
    func toggle(_ label: String) -> XCUIElement {
        let row = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the switch \(label)")
        app.reveal(row)
        return row
    }

    func flip(_ label: String, to on: Bool) {
        let row = toggle(label), inner = row.switches.firstMatch
        (inner.exists ? inner : row).tap()
        wait("\(label) is \(on ? "on" : "off")", 4) { toggle(label).value as? String == (on ? "1" : "0") }
    }

    /// Says yes to iOS asking for the phone's own data, if it asks: it does
    /// so only the first time.
    func allow() {
        let yes = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow' OR label == 'OK' OR label == 'Continue'"))
        // Contacts asks twice: may Kore see them, then which.
        for _ in 0..<2 where yes.firstMatch.waitForExistence(timeout: 4) {
            let full = yes.matching(NSPredicate(format: "label CONTAINS 'Full'")).firstMatch
            (full.exists ? full : yes.firstMatch).tap()
        }
    }
}
