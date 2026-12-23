import XCTest

final class Compare: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "app.kore.sharecompare")
    let out = ProcessInfo.processInfo.environment["SHOTS"]!
    let scheme = ProcessInfo.processInfo.environment["SCHEME"]!
    /// The sheets to open: both, unless the run only times one.
    let sheets = ProcessInfo.processInfo.environment["SHEETS"].map { [$0] } ?? ["Kore Tauri", "Kore Native"]

    func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(scheme)-\(name).png"))
    }
    func button(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    func open(_ what: String, in kore: String) -> Bool {
        app.launchEnvironment = ["VAULT": ProcessInfo.processInfo.environment["VAULT"]!]
        XCUIDevice.shared.appearance = scheme == "dark" ? .dark : .light
        app.terminate(); app.launch()
        app.buttons[what].tap()
        let cell = app.cells[kore].firstMatch
        _ = app.cells["Reminders"].firstMatch.waitForExistence(timeout: 8)
        for _ in 0..<4 where !(cell.exists && cell.isHittable) {
            let row = app.cells.matching(NSPredicate(format: "label IN {'Reminders','Safari','Kore','Kore Dev','Messages','Mail'}")).firstMatch
            let y = row.exists ? row.frame.midY : 200
            app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: 330, dy: y)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: 80, dy: y)))
            Thread.sleep(forTimeInterval: 0.6)
        }
        guard cell.exists else { shot("missing-\(what)-\(kore)"); XCTFail("no \(kore) for \(what)"); return false }
        cell.tap()
        guard button("Save to").waitForExistence(timeout: 12) else { shot("nosheet-\(what)-\(kore)"); XCTFail("no sheet: \(kore) \(what)"); return false }
        Thread.sleep(forTimeInterval: 2.5) // the preview's picture
        return true
    }

    func testSheets() {
        for kore in sheets {
            let k = kore == "Kore Tauri" ? "tauri" : "native"
            for what in ["X post", "X words", "Web link", "Plain text", "Photo", "PDF"] {
                guard open(what, in: kore) else { continue }
                shot("\(what)-\(k)")
                if what == "X post", kore == "Kore Native", sheets.count > 1 {
                    // The X type is the default; the post goes in the AI raccolta.
                    XCTAssertTrue(button("Save to X").exists, "X is the default for an X post")
                    let chip = app.buttons["AI"].firstMatch
                    XCTAssertTrue(chip.waitForExistence(timeout: 4), "the raccolta chips")
                    chip.tap(); shot("x raccolta-\(k)")
                    // A new one, typed and saved with no Return: XBookmarksTests finds it in the note.
                    app.buttons["New raccolta"].firstMatch.tap()
                    let field = app.textFields["New raccolta"].firstMatch
                    XCTAssertTrue(field.waitForExistence(timeout: 4), "a field for the new raccolta")
                    field.tap(); field.typeText("Reading")
                    shot("x new raccolta-\(k)")
                }
                if what == "Web link" {
                    button("A note").tap(); shot("pick note-\(k)")
                    app.staticTexts["Reading list"].firstMatch.tap(); shot("note picked-\(k)")
                    button("Save to").tap(); Thread.sleep(forTimeInterval: 2)
                    guard open(what, in: kore) else { continue }
                    button("A folder").tap(); shot("pick folder-\(k)")
                    if app.buttons["Done"].exists { app.buttons["Done"].tap() }
                    shot("folder picked-\(k)")
                    button("Save to").tap(); Thread.sleep(forTimeInterval: 2)
                    guard open("Photo", in: kore) else { continue }
                    button("Today").tap()
                }
                button("Save to").tap()
                Thread.sleep(forTimeInterval: 2)
            }
        }
    }
}
