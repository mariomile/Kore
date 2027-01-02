import XCTest

/// The iPhone's bar of four icons, the menu each one holds with its own +,
/// the Notes home in cards, and a new note that has no file until it is
/// written.
final class TabBarFlowTests: KoreFlowTestCase {
    /// The menu's rows are 44 tall over the icon; the last one, the +, is the first up from the finger.
    private func hold(_ tab: String, row: Int, shot name: String) {
        let icon = app.buttons[tab].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 8), "\(tab) is in the bar")
        let start = icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let over = start.withOffset(CGVector(dx: 0, dy: -74 - 44 * CGFloat(row - 1)))
        // The menu goes as the finger lets go: its picture is taken while it holds.
        let picture = Timer(timeInterval: 1.6, repeats: false) { _ in MainActor.assumeIsolated { self.shot(name) } }
        RunLoop.main.add(picture, forMode: .common)
        start.press(forDuration: 0.8, thenDragTo: over, withVelocity: .slow, thenHoldForDuration: 1.5)
        picture.invalidate()
        XCTAssertFalse(app.descendants(matching: .any)["tab-hold-menu"].firstMatch.waitForExistence(timeout: 0.5), "letting go closes the menu")
    }

    private var files: [String] {
        (FileManager.default.enumerator(atPath: vault.path)?.compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".md") }
    }

    private func seed() throws {
        for (path, text) in ["Trips/Lisbon.md": "# Lisbon\n\nThe tram up the hill at sunset.\n", "Trips/Porto.md": "# Porto\n\n- [ ] Book the train\n",
                             "Garden/Beds.md": "---\npinned: true\n---\n# Beds\n\nTomatoes by the south wall.\n", "Groceries.md": "# Groceries\n\nMilk and bread.\n"] {
            try write(text, to: path)
        }
    }

    func testTheBarHasFourIconsAndNoPlus() throws {
        try seed()
        launch(theme: scheme)
        let bar = ["Daily", "Notes", "Tasks", "Chat"].map { app.buttons[$0].firstMatch.frame }
        XCTAssertEqual(bar.map(\.minX), bar.map(\.minX).sorted(), "in their order: \(bar)")
        for frame in bar { XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44, "a finger's target: \(bar)") }
        XCTAssertEqual((bar[0].minX + bar[3].maxX) / 2, app.frame.midX, accuracy: 1, "in the middle: \(bar)")
        XCTAssertFalse(app.buttons["New"].exists, "no + in the bar")
        shot("bar-daily")
    }

    func testEachIconsPlusMakesItsOwn() throws {
        try seed()
        launch(theme: scheme)
        hold("Notes", row: 1, shot: "hold-notes")
        XCTAssertTrue(app.buttons["draft-folder"].firstMatch.waitForExistence(timeout: 8), "Notes' + is a new note")
        app.buttons["back-history"].firstMatch.tap()
        hold("Tasks", row: 1, shot: "hold-tasks")
        XCTAssertTrue(app.buttons["High priority"].firstMatch.waitForExistence(timeout: 8), "Tasks' + is a new task")
        shot("hold-tasks-new")
        app.terminate()
        launch(theme: scheme)
        hold("Chat", row: 1, shot: "hold-chat")
        XCTAssertTrue(app.descendants(matching: .any)["chat-composer"].firstMatch.waitForExistence(timeout: 8), "Chat's + is a new chat")
        app.terminate()
        launch(theme: scheme)
        hold("Daily", row: 1, shot: "hold-daily")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "Daily's + writes in today")
        app.typeText("From the bar")
        wait("the words are on today's daily") { read("daily/\(Date.now.localDay).md")?.contains("From the bar") == true }
    }

    func testAMemoRecordsFromDaily() throws {
        launch(theme: scheme)
        app.buttons["Record for today"].firstMatch.tap()
        let stop = app.buttons["audio-memo-stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "it records as it opens")
        Thread.sleep(forTimeInterval: 2)
        shot("record-sheet")
        stop.tap()
        wait("the recording is in the vault", 20) {
            (try? FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("assets").path))?.contains { $0.hasSuffix(".m4a") } == true
        }
    }

    func testTheNotesHomeShowsNotesAsCards() throws {
        try seed()
        // The last one written is the first card: longer than a card, as most real notes are.
        Thread.sleep(forTimeInterval: 1.1)
        let ferry = "The ferry leaves the north pier at seven, and every other boat waits for the tide before it follows it out."
        try write("# Porto by the river and its ferries\n\n" + Array(repeating: ferry, count: 6).joined(separator: "\n\n") + "\n", to: "Trips/Porto.md")
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Recently edited"].firstMatch.waitForExistence(timeout: 8), "nothing opened yet: what changed last")
        XCTAssertTrue(app.named("All notes").exists, "with the way to all of them")
        for place in ["Beds", "Trips", "Garden"] { XCTAssertTrue(app.named(place).exists, "\(place) is on the home") }
        shot("notes-home")
        let card = app.scrollViews["recent-notes"].buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lisbon'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "a note is a card")
        // Four notes written in the same second come in any order: its card may be further along.
        for _ in 0..<3 where card.frame.midX > app.frame.maxX { app.scrollViews["recent-notes"].firstMatch.swipeLeft() }
        card.tap()
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 8), "it opens its note")
        app.buttons["back-history"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Recently opened"].firstMatch.waitForExistence(timeout: 8), "and is the first of the opened ones")
        app.swipeUp()
        shot("notes-home-end")
    }

    func testTheFirstNoteIsOfferedOnAnEmptyVault() throws {
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write your first note'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        shot("notes-home-empty")
        first.tap()
        XCTAssertTrue(app.buttons["draft-folder"].firstMatch.waitForExistence(timeout: 8), "it starts one")
    }

    func testSearchStartsWithCardsAndNamesFolders() throws {
        try seed()
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        app.buttons["Search notes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1.5)
        shot("search-start")
        app.typeText("tri")
        let trips = app.descendants(matching: .any)["search-folders"].firstMatch.buttons.firstMatch
        XCTAssertTrue(trips.waitForExistence(timeout: 8), "a folder is found by its name")
        shot("search-folder")
        trips.tap()
        XCTAssertTrue(app.buttons["New note in Trips"].firstMatch.waitForExistence(timeout: 8), "and opens")
    }

    /// Opened and left, a new note never was; written, it is in the folder picked.
    func testANewNoteHasNoFileUntilItIsWritten() throws {
        try seed()
        launch(theme: scheme)
        let before = files.sorted()
        app.buttons["Notes"].firstMatch.tap()
        app.buttons["New note"].firstMatch.tap()
        let folder = app.buttons["draft-folder"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 8), "it says where it goes")
        XCTAssertFalse(app.buttons["Note actions"].firstMatch.exists, "nothing to act on yet")
        Thread.sleep(forTimeInterval: 2)
        shot("new-note")
        app.buttons["back-history"].firstMatch.tap()
        XCTAssertTrue(app.named("All notes").waitForExistence(timeout: 8))
        XCTAssertEqual(files.sorted(), before, "left untouched it leaves no file")

        app.buttons["New note"].firstMatch.tap()
        XCTAssertTrue(folder.waitForExistence(timeout: 8))
        folder.tap()
        let trips = app.buttons["Trips"].firstMatch
        XCTAssertTrue(trips.waitForExistence(timeout: 5), "the vault's folders")
        shot("new-note-folders")
        trips.tap()
        wait("the bar names it") { folder.label == "Folder, Trips" }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard stays")
        app.typeText("Madeira")
        wait("the note is in the folder picked") { files.contains("Trips/Untitled.md") }
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 5), "now it is a note like any other")
        XCTAssertEqual(files.count, before.count + 1, "one file: \(files)")
        shot("new-note-written")
        app.buttons["back-history"].firstMatch.tap()
        wait("left, its file takes its title") { files.contains("Trips/madeira.md") && files.count == before.count + 1 }
    }

    /// Kore closed right after the first letters: the note is there the next time.
    func testANewNotesFirstLettersOutliveTheApp() throws {
        try seed()
        launch(theme: scheme)
        let before = files.count
        app.buttons["Notes"].firstMatch.tap()
        app.buttons["New note"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "it waits for the title")
        app.typeText("Ferry")
        XCUIDevice.shared.press(.home)
        // What is typed is saved as the app leaves the screen.
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5), "Kore is left")
        app.terminate()
        wait("the first letters are on disk") { files.count == before + 1 }
        app.launch()
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.named("Ferry").waitForExistence(timeout: 8), "and in Notes")
        shot("new-note-after-closing")
    }
}
