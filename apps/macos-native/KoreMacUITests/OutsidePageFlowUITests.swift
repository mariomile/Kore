import AppKit
import XCTest

/// Open With > Kore on the real app: files that are not in the vault open in
/// a tab where they are, a note is written in place, and "Add to vault" puts
/// a copy in the folder used last. ci/seed-flows.py writes them beside the vault.
final class OutsidePageFlowUITests: KoreFlowTestCase {
    private var folder: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_OUTSIDE"] ?? "") }

    private func open(_ name: String, in app: XCUIApplication) {
        let windows = app.windows.count
        openInRunningApp(folder.appendingPathComponent(name), app)
        XCTAssertTrue(element(app, "outside.header").staticTexts[name].waitForExistence(timeout: 15), "\(name) opens in Kore")
        XCTAssertEqual(app.windows.count, windows, "in the window that is there")
    }

    /// As Finder does it: the copy that runs takes the file. `app.open` starts
    /// one more Kore for each file, and those stay in front of every later flow.
    private func openInRunningApp(_ file: URL, _ app: XCUIApplication) {
        addTeardownBlock { app.terminate() }
        let opened = expectation(description: "Kore takes \(file.lastPathComponent)")
        var failure: Error?
        if let kore = NSRunningApplication.runningApplications(withBundleIdentifier: "app.kore.native.mac").first?.bundleURL {
            let how = NSWorkspace.OpenConfiguration()
            how.createsNewApplicationInstance = false
            NSWorkspace.shared.open([file], withApplicationAt: kore, configuration: how) { _, error in
                failure = error
                opened.fulfill()
            }
        } else {
            failure = CocoaError(.fileNoSuchFile)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 15)
        guard let failure else { return }
        print("[e2e] \(file.lastPathComponent) not opened as Finder does: \(failure)")
        app.terminate()
        app.open(file)
    }

    private func place(_ app: XCUIApplication, says words: String) {
        let label = element(app, "outside.place")
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        XCTAssertTrue("\(label.label) \(label.value as? String ?? "")".contains(words), "“\(label.label)” says \(words)")
    }

    private func start(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(extra)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        return app
    }

    func testAPDFInANoteOpensFromBesideIt() {
        let app = start()
        open("loop-notes.md", in: app)
        let card = element(app, "embed.pdf")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the PDF beside the note shows as a card")
        shot(app, "outside-note-pdf")
        card.click()
        XCTAssertTrue(element(app, "outside.header").staticTexts["lake-loop.pdf"].waitForExistence(timeout: 15), "a click opens it")
    }

    func testANoteIsWrittenInPlaceThenItsCopyGoesInTheVault() throws {
        let app = start()
        open("route-notes.md", in: app)
        place(app, says: "Not in your vault")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        shot(app, "outside-note")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("Bring a torch.")
        let file = folder.appendingPathComponent("route-notes.md")
        let saved = NSPredicate { _, _ in (try? String(contentsOf: file, encoding: .utf8))?.contains("Bring a torch.") == true }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: saved, evaluatedWith: nil)], timeout: 10), .completed, "the original file has the words")

        element(app, "outside.add").click()
        let rows = app.descendants(matching: .any).matching(identifier: "folderpicker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the folders show")
        shot(app, "outside-picker")
        app.typeText("Knowledge")
        sleep(1)
        shot(app, "outside-picker-search")
        app.typeText("\r")
        XCTAssertTrue(element(app, "outside.header").waitForNonExistence(timeout: 10), "the tab is on the copy")
        shot(app, "outside-added")
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        XCTAssertTrue(try String(contentsOf: vault.appendingPathComponent("Knowledge/route-notes.md"), encoding: .utf8).contains("Bring a torch."))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the original stays")

        // The folder used last is ready: Return is enough.
        open("map.png", in: app)
        element(app, "outside.add").click()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(rows.firstMatch.label.contains("Last used"), rows.firstMatch.label)
        app.typeText("\r")
        XCTAssertTrue(element(app, "outside.header").waitForNonExistence(timeout: 10))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("Knowledge/map.png").path))
    }

    func testEveryKindOfFileOpensWhereItIs() {
        let app = start()
        for name in ["lake-loop.pdf", "trail.html", "map.png", "board.canvas", "locked.md"] {
            open(name, in: app)
            sleep(2)
            shot(app, "outside-" + name.replacingOccurrences(of: ".", with: "-"))
        }
        place(app, says: "Read only")
        element(app, "outside.header").buttons["More"].click()
        XCTAssertTrue(app.buttons["Show in Finder"].waitForExistence(timeout: 5))
        shot(app, "outside-more")
        app.typeKey(.escape, modifierFlags: [])

        open("lake-loop.pdf", in: app)
        menu(app, "Split Right")
        sleep(1)
        shot(app, "outside-split")
    }

    func testTheDarkLook() {
        let app = start(["-kore.mac.theme", "dark"])
        for name in ["lake-loop.pdf", "map.png", "board.canvas", "route-notes.md"] {
            open(name, in: app)
            sleep(2)
            shot(app, "outside-dark-" + name.replacingOccurrences(of: ".", with: "-"))
        }
        element(app, "outside.add").click()
        sleep(1)
        shot(app, "outside-dark-picker")
    }
}
