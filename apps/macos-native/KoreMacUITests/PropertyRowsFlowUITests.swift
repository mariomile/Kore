import XCTest

/// A note's properties under the mouse and the keyboard, on the real app, in
/// light and dark: going from value to value, typing, picking and leaving,
/// with every row staying where it was.
final class PropertyRowsFlowUITests: KoreFlowTestCase {
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }

    private func holds(_ note: String, _ words: String, _ why: String) { expect(words, in: note, held: true, why) }
    private func lacks(_ note: String, _ words: String, _ why: String) { expect(words, in: note, held: false, why) }

    private func expect(_ words: String, in note: String, held: Bool, _ why: String) {
        let file = "\(vault)/\(note).md"
        func text() -> String? { try? String(contentsOfFile: file, encoding: .utf8) }
        for _ in 0..<40 where text()?.contains(words) != held { usleep(250_000) }
        XCTAssertEqual(text()?.contains(words), held, "\(why): \((text() ?? "").prefix(400))")
    }

    /// The value the keyboard is on, when it is not one typed in place.
    private func isOn(_ app: XCUIApplication, _ name: String) {
        let on = element(app, "property.focused")
        XCTAssertTrue(on.waitForExistence(timeout: 5), "the keyboard is on \(name)")
        XCTAssertEqual(on.label, name)
    }

    /// The search of the card that is up. Typing in it, not in the app, also
    /// says the caret is there.
    private func card(_ app: XCUIApplication, _ why: String) -> XCUIElement {
        let field = app.popovers.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), why)
        return field
    }

    private func open(_ theme: String, _ note: String) -> XCUIApplication {
        let app = launch(["-kore.mac.theme", theme])
        quickOpen(app, note)
        let fold = app.buttons["5 empty"].firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: 30), "the empty fields fold")
        fold.click()
        XCTAssertTrue(app.textFields["Holder"].firstMatch.waitForExistence(timeout: 5), "they open")
        app.buttons["1 not in Berth"].firstMatch.click()
        XCTAssertTrue(app.textFields["agent"].firstMatch.waitForExistence(timeout: 5), "so does the note's own field")
        return app
    }

    func testTheKeyboardGoesThroughEveryValue() {
        for theme in ["light", "dark"] {
            let note = "Berth flow \(theme)", app = open(theme, note)
            let add = app.buttons["Add a property"].firstMatch, foot = add.frame.minY
            func still(_ step: String) {
                shot(app, "rows-\(theme)-\(step)")
                XCTAssertEqual(add.frame.minY, foot, accuracy: 0.5, "\(step): no row changed its height")
            }
            still("open")

            // A yes or no.
            app.textFields["Quay"].firstMatch.click()
            app.typeKey(.tab, modifierFlags: [])
            isOn(app, "Insured")
            app.typeText(" ")
            holds(note, "insured: true", "Space ticks it")
            let tick = app.buttons["Insured"].firstMatch
            tick.click()
            holds(note, "insured: false", "a click clears it")
            let circle = tick.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 7, dy: 0))
            circle.click()
            holds(note, "insured: true", "a click in the middle of the empty circle ticks it")
            circle.click()
            tick.click()
            holds(note, "insured: true", "and so does one on its row")

            // Text: typed, and written as Tab leaves it.
            let holder = app.textFields["Holder"].firstMatch
            holder.click()
            app.typeText("North quay")
            still("typing")
            app.typeKey(.tab, modifierFlags: [])
            holds(note, "holder: North quay", "Tab writes the text")

            // Number: a typo writes nothing.
            app.typeText("deep")
            app.typeKey(.tab, modifierFlags: [])
            isOn(app, "Until")
            still("date-focused")
            app.typeKey(.tab, modifierFlags: .shift)
            app.typeText("12")
            app.typeKey(.downArrow, modifierFlags: [])
            holds(note, "depth: 12", "the arrow writes the number")
            isOn(app, "Until")

            // Date: Return opens the calendar, Esc closes it, the keyboard stays.
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "Return opens the calendar")
            still("calendar")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "Esc closes it")
            isOn(app, "Until")

            // Select, by the first letters.
            app.typeKey(.downArrow, modifierFlags: [])
            isOn(app, "Stage")
            app.typeKey(.return, modifierFlags: [])
            card(app, "Return opens the options").typeText("moor\r")
            holds(note, "stage: Moored", "Return picks the option")
            still("option-picked")
            isOn(app, "Stage")

            // Relations: two notes in one go, then the last one out again.
            app.typeKey(.tab, modifierFlags: [])
            isOn(app, "Papers")
            app.typeKey(.return, modifierFlags: [])
            card(app, "Return opens the notes").typeText("tide tab")
            app.typeText("\r")
            holds(note, "[[Tide table]]", "Return links the note")
            app.typeText("crane rot")
            app.typeText("\r")
            holds(note, "[[Crane rota]]", "the picker stays open for another")
            shot(app, "rows-\(theme)-relations")
            app.typeKey(.escape, modifierFlags: [])
            still("relations-linked")
            isOn(app, "Papers")
            app.typeKey(.delete, modifierFlags: [])
            lacks(note, "[[Crane rota]]", "Delete drops the last note")
            holds(note, "[[Tide table]]", "and leaves the first")

            // The note's own field, then the note's text.
            app.typeKey(.tab, modifierFlags: [])
            app.typeText("harbour bot")
            app.typeKey(.tab, modifierFlags: [])
            holds(note, "agent: harbour bot", "the note's own field is the last one")
            app.typeKey(.downArrow, modifierFlags: .command)
            app.typeText("Typed after")
            holds(note, "The berth is ready.\nTyped after", "past the last value the keyboard is back in the note's text")
            app.terminate()
        }
    }

    /// The day `after` days from today, as a file keeps it.
    private func day(_ after: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: Calendar.current.date(byAdding: .day, value: after, to: .now)!)
    }

    func testTheArrowsWalkTheCalendar() {
        let note = "Berth flow calendar"
        for (index, theme) in ["light", "dark"].enumerated() {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, note)
            if index == 0 {
                let fold = app.buttons["5 empty"].firstMatch
                XCTAssertTrue(fold.waitForExistence(timeout: 30), "the empty fields fold")
                fold.click()
            }
            // Empty it starts from today, then from the day it holds.
            app.buttons["Until"].firstMatch.click()
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "a click opens the calendar")
            sleep(1)
            shot(app, "rows-calendar-\(theme)")
            app.typeKey(.rightArrow, modifierFlags: [])
            shot(app, "rows-calendar-arrow-\(theme)")
            app.typeKey(.return, modifierFlags: [])
            holds(note, "until: \(day(index + 1))", "Return picks the next day")
            XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "and closes the calendar")
            isOn(app, "Until")
            app.terminate()
        }
    }

    func testTheMouseEditsPicksAndCancelsWithoutMovingARow() {
        let note = "Berth flow mouse", app = open("light", note)
        let add = app.buttons["Add a property"].firstMatch, foot = add.frame.minY
        let quay = app.textFields["Quay"].firstMatch

        // A click past the words is still a click on the value.
        quay.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        app.typeText(" east")
        shot(app, "rows-mouse-typing")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(quay.value as? String, "Dock", "Esc puts the words back")
        XCTAssertEqual(add.frame.minY, foot, accuracy: 0.5, "typing moved no row")

        // A click on another value writes the one being typed.
        quay.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        app.typeText(" west")
        app.buttons["Stage"].firstMatch.click()
        holds(note, "quay: Dock west", "leaving for another value writes it")
        XCTAssertTrue(app.popovers.textFields.firstMatch.waitForExistence(timeout: 5), "and opens the other one")
        app.typeKey(.escape, modifierFlags: [])

        // The × of a tag shows over its chip and moves nothing.
        let tag = app.textViews.firstMatch.staticTexts["berth"].firstMatch, place = tag.frame
        tag.hover()
        sleep(1)
        shot(app, "rows-mouse-tag-hover")
        XCTAssertEqual(tag.frame, place, "the chip keeps its size under the pointer")
        XCTAssertEqual(add.frame.minY, foot, accuracy: 0.5, "hovering moved no row")
        app.buttons["Stage"].firstMatch.hover()
        shot(app, "rows-mouse-value-hover")
        app.buttons["Add a note to Papers"].firstMatch.click()
        XCTAssertTrue(app.popovers.textFields.firstMatch.waitForExistence(timeout: 5), "a click on Empty opens the notes")
        shot(app, "rows-mouse-relation")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(add.frame.minY, foot, accuracy: 0.5, "picking moved no row")

        // A click on a value brings the keyboard to it. Emptied with the empty
        // ones folded, it keeps its row, and no key reaches the note.
        isOn(app, "Papers")
        app.buttons["Stage"].firstMatch.click()
        card(app, "a click opens the options").typeText("left\r")
        holds(note, "stage: Left", "the option is picked")
        app.buttons["5 empty"].firstMatch.click()
        XCTAssertTrue(app.buttons["4 empty"].firstMatch.waitForExistence(timeout: 5), "folded, the filled one joins the open ones")
        app.buttons["Stage"].firstMatch.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "Esc closes them")
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        app.typeText("x")
        isOn(app, "Stage")
        shot(app, "rows-mouse-emptied")
        holds(note, "# Berth flow mouse\n\nThe berth is ready.\n", "the note's text is as it was")
        app.buttons["4 empty"].firstMatch.click()

        // A card that opens under a pointer at rest: the keys still pick its first row.
        app.buttons["Stage"].firstMatch.click()
        let second = app.popovers.buttons.matching(identifier: "picker.row").element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 5), "a click opens the options")
        second.hover()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "Esc closes them")
        isOn(app, "Stage")
        shot(app, "rows-mouse-at-rest")
        app.typeKey(.return, modifierFlags: [])
        _ = card(app, "Return opens the options")
        sleep(1)
        shot(app, "rows-mouse-at-rest-card")
        app.typeKey(.return, modifierFlags: [])
        holds(note, "stage: Booked", "Return picks the lit row, not the one under the pointer")

        // One click goes from an open card to the words of another value, and
        // quitting halfway through them keeps them.
        app.buttons["Stage"].firstMatch.click()
        _ = card(app, "a click opens the options again")
        app.textFields["Holder"].firstMatch.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "a click elsewhere closes the card")
        app.typeText("South quay")
        app.typeKey("q", modifierFlags: .command)
        holds(note, "holder: South quay", "quitting writes what was being typed")
    }
}
