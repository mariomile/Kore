import XCTest

/// The phone's own data in Kore: people from Contacts, meetings from
/// Calendar, photos in a chat. The simulator has the contacts and the photos,
/// and ci/flows.sh lets Kore read the contacts;
/// the meeting is one the app adds for this test (`-KoreSeedEvent`).
final class PhoneDataFlowTests: KoreFlowTestCase {
    func testAContactBecomesAPersonsNote() throws {
        try write("# Guests\n\n", to: "Guests.md")
        launch(theme: scheme)
        try openSettings("Connected apps")
        flip("Suggest contacts", to: true)
        shot("contacts-on")
        app.terminate()
        launch(theme: scheme)
        try open("open?path=Guests.md")
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 8))
        let page = app.textViews.firstMatch
        page.tap()
        app.typeText("[[Kate")
        let kate = app.buttons["suggestion-Kate Bell"].firstMatch
        XCTAssertTrue(kate.waitForExistence(timeout: 5), "Kate Bell, from Contacts")
        shot("contacts-suggested")
        kate.tap()
        wait("the note links to them") { read("Guests.md")?.contains("[[Kate Bell]]") == true }
        wait("their note has their email") { read("Kate Bell.md")?.contains("- Email: ") == true }
        flipOff("Suggest contacts")
    }

    func testAMeetingOfTodayIsAddedToTheDay() throws {
        launch(theme: scheme)
        try openSettings("Connected apps")
        let label = "Show today's meetings"
        // iOS may take long to ask, or miss a press while the page slides in:
        // still off and nothing asked, it is pressed again.
        var pressed = Date.distantPast
        wait("the switch is on once iOS said yes", 45) {
            let row = toggle(label), inner = row.switches.firstMatch
            if row.value as? String == "1" { return true }
            if Date.now.timeIntervalSince(pressed) > 15 {
                (inner.exists ? inner : row).tap()
                pressed = .now
                shot("calendar-asked")
            }
            allow()
            return toggle(label).value as? String == "1"
        }
        app.terminate()
        launch(["-KoreSeedEvent", "Design review"], theme: scheme)
        let meeting = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Design review at'")).firstMatch
        XCTAssertTrue(meeting.waitForExistence(timeout: 10), "the meeting under today's date")
        shot("calendar-day")
        meeting.tap()
        wait("the meeting has its note") { read("Design review.md")?.contains("- Type: #meeting") == true }
        let days = vault.appendingPathComponent("daily")
        wait("and its line on the day") {
            (try? FileManager.default.contentsOfDirectory(atPath: days.path))?.contains { read("daily/\($0)")?.contains("[[Design review]]") == true } == true
        }
    }

    /// A photo goes with the message, and is still there after a restart.
    func testAPhotoIsSentInAChatAndKept() throws {
        let chat = ["-KoreDemoChat", "YES"]
        launch(chat, theme: scheme)
        app.buttons["Chat"].firstMatch.tap()
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8), "the composer's +")
        add.tap()
        let recent = app.descendants(matching: .any)["Show recent photos"].firstMatch
        if recent.waitForExistence(timeout: 3) {
            recent.tap()
            allow()
        }
        let photo = app.buttons["Add photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "the latest photos")
        photo.tap()
        XCTAssertTrue(app.buttons["Photo added"].firstMatch.waitForExistence(timeout: 5))
        shot("chat-photo-added")
        app.buttons["Close add menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove photo"].firstMatch.waitForExistence(timeout: 5), "it waits in the composer")
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Ask your notes anything…'")).firstMatch.tap()
        let question = "What is in picture \(Int.random(in: 1000...9999))"
        app.typeText(question)
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove photo"].firstMatch.waitForNonExistence(timeout: 5), "it left with the message")
        let sent = app.descendants(matching: .any)["Photo"].firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "the message shows it")
        XCTAssertTrue(app.buttons["Copy reply"].firstMatch.waitForExistence(timeout: 30), "the reply ends")
        shot("chat-photo-sent")

        app.terminate()
        launch(chat, theme: scheme)
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Chats"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["Chats"].firstMatch.tap()
        let row = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", question)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the chat is in the list")
        row.tap()
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "with its photo")
        shot("chat-photo-kept")
    }

    /// Back as the next flow expects it.
    private func flipOff(_ label: String) {
        app.terminate()
        launch(theme: scheme)
        try? openSettings("Connected apps")
        flip(label, to: false)
    }
}
