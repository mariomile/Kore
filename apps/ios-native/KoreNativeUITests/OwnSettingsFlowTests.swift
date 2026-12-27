import XCTest

/// Settings that change the app itself, kept over a restart: the look,
/// haptics, search by meaning, and the speed it measures.
final class OwnSettingsFlowTests: KoreFlowTestCase {
    func testAThemeRepaintsKoreAndStays() throws {
        defer {
            // The other flows start from the phone's own look.
            try? openSettings("Appearance")
            app.buttons["System"].firstMatch.tap()
            app.buttons["Gray"].firstMatch.tap()
        }
        for (theme, dark) in [("Midnight", true), ("Paper", false)] {
            launch(theme: nil)
            try openSettings("Appearance")
            tap(app.buttons[theme].firstMatch)
            tap(app.buttons["Teal"].firstMatch)
            wait("the page takes the look", 5) { (brightness() < 0.4) == dark }
            shot("look-\(theme)")
            app.terminate()
            launch(theme: nil)
            wait("Kore opens in it", 5) { (brightness() < 0.4) == dark }
            try openSettings("Appearance")
            XCTAssertTrue(app.buttons[theme].firstMatch.isSelected, "\(theme) is still picked")
            app.terminate()
        }
        launch(theme: nil)
    }

    /// A test can't feel it: this is the switch, and that it stays.
    func testHapticsTurnOffAndStayOff() throws {
        launch(theme: scheme)
        try openSettings("Appearance")
        flip("Haptic feedback", to: false)
        app.terminate()
        launch(theme: scheme)
        try openSettings("Appearance")
        XCTAssertEqual(toggle("Haptic feedback").value as? String, "0", "still off")
        flip("Haptic feedback", to: true)
    }

    /// "Vegetables" is in no note: only what the words mean finds the one
    /// about beds of tomatoes, and only while the switch is on.
    func testANoteIsFoundByWhatItMeans() throws {
        try write("# Raised beds\n\nTomatoes, basil and chard by the south wall.\n", to: "Raised beds.md")
        try write("# Tax return\n\nReceipts for the accountant.\n", to: "Tax return.md")
        launch(theme: scheme)
        // The first reading of a vault takes a moment.
        wait("related by meaning", 60) {
            search("vegetables")
            return app.staticTexts["Related by meaning"].firstMatch.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(row("Raised beds").exists, "the note about tomatoes")
        shot("meaning-on")
        try openSettings("Vault", row: "vault-card")
        flip("Find notes by meaning", to: false)
        app.terminate()
        launch(theme: scheme)
        search("vegetables")
        XCTAssertFalse(app.staticTexts["Related by meaning"].firstMatch.waitForExistence(timeout: 4), "words only")
        XCTAssertFalse(row("Raised beds").exists)
        shot("meaning-off")
        try openSettings("Vault", row: "vault-card")
        flip("Find notes by meaning", to: true)
    }

    func testAboutTellsTheVersionAndItsSpeed() throws {
        try write("# One\n", to: "One.md")
        launch(theme: scheme)
        try openSettings("About Kore")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES 'Version [0-9]+[.][0-9]+[.][0-9]+'")).firstMatch.exists, "the version")
        tap(app.buttons["Speed"].firstMatch)
        XCTAssertTrue(app.navigationBars["Speed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' MB'")).firstMatch.exists, "the memory in use")
        XCTAssertTrue(app.staticTexts["list_load"].firstMatch.exists, "what this launch took")
        shot("speed")
    }

    func testANoteMovedToTheTrashLeavesTheVault() throws {
        try write("# Old list\n\nNothing to keep.\n", to: "Old list.md")
        launch(theme: scheme)
        try open("open?path=Old%20list.md")
        tap(app.buttons["Note actions"].firstMatch)
        // Pressed where it is: the menu's last line is low on the screen, and
        // the scroll `tap` would do to lift it closes the menu.
        let trash = app.buttons["Move to Trash"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 5), "the note's menu")
        trash.tap()
        XCTAssertTrue(app.staticTexts["Move to Trash?"].firstMatch.waitForExistence(timeout: 5), "Kore asks first")
        XCTAssertNotNil(read("Old list.md"), "nothing goes before the yes")
        shot("trash-asks")
        app.buttons.matching(identifier: "Move to Trash").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        wait("the note left") { read("Old list.md") == nil }
        let kept = FileManager.default.enumerator(atPath: vault.path)?.compactMap { $0 as? String }.first { $0.hasSuffix("Old list.md") }
        XCTAssertEqual(kept.flatMap(read), "# Old list\n\nNothing to keep.\n", "the vault's trash folder keeps it")
    }

    // MARK: Steps

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    private func search(_ words: String) {
        let field = app.textFields["Search anything…"].firstMatch
        if !(field.exists && field.isHittable) {
            app.buttons["Notes"].firstMatch.tap()
            let all = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
            if all.waitForExistence(timeout: 3) { all.tap() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5) && field.isHittable, "All notes has its search field")
        let clear = app.buttons["Clear search"].firstMatch
        if clear.exists { clear.tap() }
        field.tap()
        field.typeText(words)
    }

    /// How light the screen is, 0 to 1: a screenshot drawn into one pixel.
    private func brightness() -> Double {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / 765
    }
}
