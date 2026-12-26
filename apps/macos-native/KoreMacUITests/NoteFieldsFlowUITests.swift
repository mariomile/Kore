import XCTest

/// A note's properties and its drawn title on the real app (Mario
/// 2026-12-20: no way to hide the properties, the title could be selected
/// but not edited). The seeded "Fields flow" note has no `# ` line and three
/// fields, one of them empty.
final class NoteFieldsFlowUITests: KoreFlowTestCase {
    private func open(_ app: XCUIApplication, _ name: String = "Fields flow") -> XCUIElement {
        quickOpen(app, name)
        let title = element(app, "note.title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the note shows its drawn title")
        return title
    }

    /// Hide properties folds the whole panel to one line, which opens it again.
    func testThePanelFoldsAwayAndComesBack() {
        let app = launch()
        _ = open(app)
        let hide = app.buttons["Hide properties"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 10), "the panel offers Hide properties")
        hide.click()
        let show = app.buttons["Show properties"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "the folded panel is one line")
        XCTAssertTrue(app.buttons["Add a property"].waitForNonExistence(timeout: 5), "folded, the rows are gone")
        shot(app, "fields-folded")
        show.click()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the panel opens again")
        XCTAssertTrue(app.buttons["Add a property"].exists, "open, the rows are back")
    }

    /// The properties under a `# ` title fold and open with the full motion.
    /// Where the body stands is `PageFoldTests`' to measure; the pictures
    /// here are looked at.
    func testThePanelUnderATitleFoldsWithTheFullMotion() {
        let app = launch(["-KoreFullMotion", "YES"])
        quickOpen(app, "Episode flow")
        let hide = app.buttons["Hide properties"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 30), "the panel is open")
        shot(app, "fold-open")
        hide.click()
        let show = app.buttons["Show properties"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "the folded panel is one line")
        sleep(1)
        shot(app, "fold-closed")
        show.click()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the panel opens again")
        sleep(1)
        shot(app, "fold-open-again")
    }

    /// The properties open and close, and the title over them stays: one named
    /// by its file, one written in the note. Screenshots all along the way.
    func testTheTitleStaysStillWhileThePropertiesFold() throws {
        for theme in ["light", "dark"] {
            for note in ["Fields flow", "Harbour plan \(theme)"] {
                let app = launch(["-KoreFullMotion", "YES", "-kore.mac.theme", theme])
                quickOpen(app, note)
                let hide = app.buttons["Hide properties"].firstMatch, show = app.buttons["Show properties"].firstMatch
                XCTAssertTrue(hide.waitForExistence(timeout: 30), "\(note): the panel is open")
                hide.click()
                XCTAssertTrue(show.waitForExistence(timeout: 5), "\(note): the folded panel is one line")
                sleep(1)
                // The title's first words, on the line over the panel: short of
                // the caret, which stands after the last one.
                let window = app.windows.firstMatch, place = show.frame, origin = window.frame.origin
                let strip = CGRect(x: place.minX - origin.x, y: place.minY - origin.y - 40, width: 100, height: 38)
                let rest = try pixels(of: window, in: strip)
                XCTAssertGreaterThan(Set(rest).count, 8, "\(note): the title shows")
                // An odd number of clicks: the note is left open, as it was,
                // since the next launch remembers.
                for turn in 1...5 {
                    (turn % 2 == 1 ? show : hide).click()
                    for frame in 1...5 {
                        let moved = zip(try pixels(of: window, in: strip), rest).count { abs(Int($0) - Int($1)) > 40 }
                        XCTAssertLessThan(moved, rest.count / 200, "\(note) \(theme), click \(turn), frame \(frame): the title is as it was")
                        if frame == 1, turn <= 2 { shot(app, "title-still-\(theme)-\(note.prefix(6))-\(turn)") }
                    }
                    sleep(1)
                }
                app.terminate()
            }
        }
    }

    /// What `window` shows in `area`, as bytes.
    private func pixels(of window: XCUIElement, in area: CGRect) throws -> [UInt8] {
        let image = try XCTUnwrap(window.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = CGFloat(image.width) / window.frame.width
        let cut = try XCTUnwrap(image.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral))
        var bytes = [UInt8](repeating: 0, count: cut.width * cut.height)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        return bytes
    }

    /// A field's name menu hides it from every note: it folds with the empty
    /// one behind "2 empty or hidden", and Show in notes brings it back.
    func testAFieldHidesFromNotesAndShowsAgain() {
        let app = launch()
        _ = open(app)
        XCTAssertTrue(app.buttons["1 empty"].firstMatch.waitForExistence(timeout: 10), "the empty field folds")
        let owner = named(app, "owner")
        XCTAssertTrue(owner.waitForExistence(timeout: 10), "the owner field shows")
        pick(app, "Hide in notes", from: owner)
        let more = app.buttons["2 empty or hidden"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the hidden field folds with the empty one")
        shot(app, "fields-hidden")
        more.click()
        let shown = named(app, "owner")
        XCTAssertTrue(shown.waitForExistence(timeout: 5), "unfolded, the hidden field shows")
        pick(app, "Show in notes", from: shown)
        XCTAssertTrue(app.buttons["1 empty"].firstMatch.waitForExistence(timeout: 10), "shown again, only the empty field folds")
    }

    /// A long list (an episode's `runs:`) wraps inside the value column: the
    /// other fields stay on the page, beside the window's leading edge
    /// (Mario 2026-12-21: the run pills spanned the window, every other row
    /// was pushed off the left edge and the page showed a hole).
    func testALongListWrapsAndKeepsTheOtherFields() {
        let app = launch()
        quickOpen(app, "Episode flow")
        let agent = named(app, "agent")
        XCTAssertTrue(agent.waitForExistence(timeout: 30), "the agent field shows")
        let runs = named(app, "runs")
        XCTAssertTrue(runs.waitForExistence(timeout: 10), "the runs field shows")
        let window = app.windows.firstMatch.frame
        let body = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'Episode flow body' OR label CONTAINS 'Episode flow body'")).firstMatch
        shot(app, "fields-long-list")
        XCTAssertTrue(window.contains(agent.frame), "the agent field sits inside the window: \(agent.frame) in \(window)")
        XCTAssertTrue(window.contains(runs.frame), "the runs field sits inside the window: \(runs.frame) in \(window)")
        // The wrapped list is measured at its real height, so the panel (and
        // the text under it, placed by the panel's height) grows with it.
        let list = app.buttons["runs"].firstMatch
        XCTAssertTrue(list.exists, "the runs value is one button")
        XCTAssertGreaterThan(list.frame.height, 100, "twelve runs wrap over several lines: \(list.frame)")
        let add = app.buttons["Add a property"].firstMatch
        XCTAssertTrue(add.exists, "the panel ends with Add a property")
        XCTAssertGreaterThanOrEqual(add.frame.minY, list.frame.maxY - 1, "the panel grows with the list")
        XCTAssertTrue(body.waitForExistence(timeout: 5), "the body shows")
    }

    /// A note with nothing under its title keeps its order while empty lines
    /// come and go: title, properties, text, backlinks, none over another.
    func testEmptyLinesNeverMoveThePropertiesOfAnEmptyNote() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme]), title = "Harbour plan \(theme)"
            quickOpen(app, title)
            let editor = app.textViews.firstMatch, add = app.buttons["Add a property"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 30), "the properties show")
            let links = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Incoming backlink'")).firstMatch
            XCTAssertTrue(links.waitForExistence(timeout: 20), "the backlinks show")
            let place = add.frame.minY
            func check(_ step: String, _ ending: String) {
                sleep(1)
                XCTAssertTrue((editor.value as? String ?? "").hasSuffix("# \(title)" + ending), "\(step): the keys reached the note: \((editor.value as? String).debugDescription)")
                shot(app, "empty-note-\(theme)-\(step)")
                XCTAssertEqual(add.frame.minY, place, accuracy: 1, "\(step): the properties stay under the title")
                XCTAssertGreaterThan(links.frame.minY, add.frame.maxY, "\(step): the backlinks are under the properties")
            }
            check("opened", "\n")
            // The empty page under the backlinks: the caret goes to the note's end.
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
            app.typeKey(.downArrow, modifierFlags: .command)
            app.typeText("\r\r\r")
            // Three lines down, over the block break under the title.
            check("three-lines", "\n\n\n\n\n")
            // Three lines up, then the line under the title goes with its break.
            for _ in 0..<4 { app.typeKey(.delete, modifierFlags: []) }
            check("title-only", "")
            // Return at the end of a heading starts a bullet.
            app.typeText("\r")
            check("one-bullet", "\n- ")
            app.terminate()
        }
    }

    /// Properties shown and hidden over one empty bullet, with Return, undo
    /// and the arrows between, then the backlinks opened: everything keeps its
    /// order, and a title with a word no dictionary has stays as it was.
    func testShowingPropertiesBetweenKeysKeepsThePageInOrder() throws {
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        for theme in ["light", "dark"] {
            let speed = vault.deletingLastPathComponent().appendingPathComponent("speed-\(UUID().uuidString).json")
            let app = launch(["-kore.mac.theme", theme, "-KoreSpeedFile", speed.path]), title = "Harbur log \(theme)"
            quickOpen(app, title)
            let editor = app.textViews.firstMatch
            let show = app.buttons["Show properties"].firstMatch, hide = app.buttons["Hide properties"].firstMatch
            let links = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Incoming backlinks (2)'")).firstMatch
            XCTAssertTrue(links.waitForExistence(timeout: 30), "the two backlinks show")
            let titles = app.buttons.matching(NSPredicate(format: "label IN %@ OR title IN %@", ["Buoy list \(theme)", "Winch list \(theme)"], ["Buoy list \(theme)", "Winch list \(theme)"]))
            // On the page, under the header: the sidebar lists the same notes.
            func sources(_ count: Int, _ why: String) {
                let place = links.frame
                let found = titles.allElementsBoundByIndex.map { $0.frame }.filter { $0.minY > place.minY && $0.minX > place.minX - 40 }
                XCTAssertEqual(found.count, count, "\(why): header \(place), titles \(found)")
            }
            sources(0, "folded, the backlinks are their header line alone")
            if hide.exists { hide.click() }
            XCTAssertTrue(show.waitForExistence(timeout: 5), "the properties are one line")
            sleep(1)
            let place = show.frame.minY
            // `over`: the empty lines shown above the title, which push the whole
            // page down. The first newline is the break between two blocks and
            // shows nothing (BlockGaps), so a shown line is written as two.
            func check(_ step: String, over blank: Int = 0) {
                sleep(1)
                shot(app, "folds-\(theme)-\(step)")
                let isOpen = hide.exists, last = isOpen ? hide : show
                // The first field, under the tags' row.
                let first = isOpen ? named(app, "description") : show
                let text = editor.value as? String ?? "", written = blank == 0 ? 0 : blank + 1
                XCTAssertTrue(text.contains("---\n" + String(repeating: "\n", count: written) + "# \(title)\n"), "\(step): the title is as it was: \(text.debugDescription)")
                XCTAssertEqual(first.frame.minY, place + (isOpen ? 32 : 0) + CGFloat(blank) * 32, accuracy: 12, "\(step): the properties are right under the title")
                XCTAssertGreaterThan(links.frame.minY, last.frame.maxY, "\(step): the backlinks are under the properties")
            }
            func press(_ keys: (XCUIKeyboardKey, XCUIElement.KeyModifierFlags)...) { for (key, flags) in keys { app.typeKey(key, modifierFlags: flags) } }
            func clickText() { show.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 40, dy: 28)).click() }

            check("opened")
            clickText()
            press((.downArrow, .command))
            show.click()
            check("shown")
            hide.click()
            check("hidden")
            clickText()
            // Out of the bullet, up to the title's first letter, and Return there.
            press((.downArrow, .command), (.return, []), (.downArrow, []), (.upArrow, []), (.return, []))
            check("returns", over: 1)
            app.typeKey("z", modifierFlags: .command)
            press((.rightArrow, .command), (.return, []))
            check("undone")
            // Into the title's own word, where macOS opened its guesses.
            press((.upArrow, .command), (.rightArrow, []), (.rightArrow, []), (.rightArrow, []), (.rightArrow, []), (.rightArrow, []))
            sleep(2)
            check("in-the-title")
            press((.downArrow, []))
            clickText()
            check("out-of-the-title")
            show.click()
            check("shown-again")
            links.click()
            check("backlinks-open")
            sources(2, "open, each note that links here")
            app.buttons["4 empty"].firstMatch.click()
            check("empty-shown")
            app.typeText("\r")
            check("empty-shown-return")
            app.buttons["4 empty"].firstMatch.click()
            check("empty-folded")
            links.click()
            check("backlinks-closed")
            sources(0, "closed again, no title is left behind")
            for _ in 1...5 { links.click() }
            check("backlinks-clicked-fast")
            sources(2, "five clicks in a row leave it open")
            links.click()
            hide.click()
            check("hidden-again")
            app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Quit'")).firstMatch.click()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "Kore quits")
            let log = try String(contentsOf: speed, encoding: .utf8)
            print("[e2e] folds \(theme): \(log)")
            XCTAssertTrue(log.contains("\"action\":\"fold\""), "each fold was timed")
        }
    }

    /// The drawn title takes the keyboard: typed, Enter renames the note
    /// (its own seeded note, so the other flows keep theirs).
    func testTheDrawnTitleIsEditable() {
        let app = launch()
        let title = open(app, "Title flow")
        title.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Title flow renamed\r")
        sleep(2)
        shot(app, "fields-title")
        let renamed = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'Title flow renamed' OR label CONTAINS 'Title flow renamed'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 15), "the new name shows on the page")
    }
}
