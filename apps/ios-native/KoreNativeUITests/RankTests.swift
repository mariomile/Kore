import XCTest

/// Search finds a note by what its body says, not only its title (Mario
/// 2026-12-21: a Naval highlight in a long Readwise note sat 6th to 13th,
/// under short notes holding the same common words apart). Runs on the vault
/// from `ci/make-rank-vault.py`:
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test … -only-testing:KoreNativeUITests/RankTests
final class RankTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO",
                               "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/rank-\(tag)-\(scheme).png"))
    }

    private var field: XCUIElement { app.textFields["Search anything…"] }

    private func search(_ query: String) {
        // Daily keeps a pull-to-search field out of reach: All notes' is the one to type in.
        if !(field.exists && field.isHittable) {
            app.buttons["Notes"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.8)
            let all = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
            if all.waitForExistence(timeout: 3) { all.tap() }
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5) && field.isHittable, "All notes has its search field")
        let clear = app.buttons["Clear search"].firstMatch
        if clear.exists { clear.tap() }
        field.tap()
        field.typeText(query)
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// The result rows whose label starts with `title`, top to bottom.
    private func rows(_ title: String) -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Whether any element says `words`: a row's button may fold its texts into its own label.
    private func shows(_ words: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }

    /// A quote from the long note puts that note above every short note
    /// that merely holds the same words.
    func testAQuoteFindsTheNoteThatSaysItFirst() {
        for (n, query) in ["Health, love, and your mission", "Nothing else matters", "health, love"].enumerated() {
            search(query)
            let found = rows("The Almanack")
            XCTAssertTrue(found.first?.waitForExistence(timeout: 5) ?? false, "“\(query)” finds the highlights note")
            let days = (1...6).flatMap { rows("Day \($0)") }
            print("[e2e] “\(query)”: almanack y=\(found.map(\.frame.minY)) days y=\(days.map(\.frame.minY).sorted())")
            if let top = found.first?.frame.minY, let firstDay = days.map(\.frame.minY).min() {
                XCTAssertLessThan(top, firstDay, "“\(query)” ranks the note that says it above the scattered ones")
            }
            let words = String(query.dropFirst()) // the note's own capital: "health" finds "Health"
            XCTAssertTrue(shows("…" + query.prefix(1).uppercased() + words), "the row opens on “\(query)”")
            if n == 0 { shot("quote") }
        }
    }

    /// Two notes with one title both show, each with a folder hint that tells them apart.
    func testSameTitleNotesBothShowWithTheirFolders() {
        search("almanack")
        shot("same-title")
        let found = rows("The Almanack")
        print("[e2e] almanack rows: \(found.map(\.label))")
        XCTAssertEqual(found.count, 2, "both notes titled The Almanack show")
        // Each row's folder hint reads the two apart (the last folder alone says Books twice).
        print("[e2e] labels with Books: \(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Books'")).allElementsBoundByIndex.map(\.label))")
        XCTAssertTrue(shows("Readwise › Books"), "one says Readwise › Books")
        XCTAssertTrue(shows("Input › Books"), "the other says Input › Books")
    }
}
