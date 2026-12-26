import XCTest

/// Incoming backlinks at a note's foot, on a vault of its own: folded it is
/// one line, each source folds alone, and a quoted line opens its note there.
/// Run with KORE_SHOTS and KORE_SCHEME for the pictures.
final class BacklinksSectionTests: XCTestCase {
    private let app = XCUIApplication()
    private let vault = FileManager.default.temporaryDirectory.appendingPathComponent("backlinks-\(UUID().uuidString)")
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let log = (1...40).map { "Tide \($0) came in on time." }.joined(separator: "\n\n")
        var notes = [
            "Harbour plan.md": "# Harbour plan\n\nWhere the boats go this winter.\n",
            "Boatyard.md": "# Boatyard\n\n\(log)\n\nThe slip is booked through the [[Harbour plan]] until March, with two cranes and a crew of six who start on the first dry Monday of the month.\n\n- [ ] Send the [[Harbour plan]] to the crew\n- [x] Print the [[Harbour plan|winter plan]]\n",
            "Crew list.md": "# Crew list\n\nSix people, all named in the [[Harbour plan]].\n",
            "daily/2026-11-09.md": "Walked the pier.\n\n- Drew the first [[Harbour plan]]\n",
        ]
        notes["Tide log.md"] = "# Tide log\n\n\(log)\n"
        for name in ["Morning watch", "Night watch", "Spring storm"] {
            notes["\(name).md"] = "# \(name)\n\nIt is all in the [[Tide log]].\n\nThe [[Tide log]] has the hours too.\n"
        }
        for (path, text) in notes {
            let file = vault.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    override func tearDown() {
        app.terminate()
        try? FileManager.default.removeItem(at: vault)
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        pause(0.5)
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/backlinks-\(name)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func button(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
    private func line(_ words: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }

    /// `line` is over the tab bar, and over the page's fade that starts 40
    /// points above its New button.
    private func expectClearOfTheBar(_ line: XCUIElement, _ what: String) {
        XCTAssertLessThanOrEqual(line.frame.maxY, button("New").frame.minY - 40, "\(what) is clear of the bar")
    }

    private func open(_ note: String) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        app.open(URL(string: "korenative://open?path=\(note.replacingOccurrences(of: " ", with: "%20")).md")!)
    }

    /// Opened low on the screen of a long note: the page comes up as far as
    /// the section needs, once, and closing leaves the tapped line in place.
    func testTheSectionAtALongNotesEndComesIntoView() {
        open("Tide log")
        let header = button("Incoming backlinks"), screen = app.frame, last = button("Collapse Spring storm")
        XCTAssertTrue(header.waitForExistence(timeout: 15), "the section is there")
        for _ in 0..<12 where header.frame.minY > screen.height * 0.9 { app.swipeUp(velocity: .fast) }
        pause(1)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: screen.height * 0.75 - header.frame.minY)), withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.5)
        XCTAssertGreaterThan(header.frame.minY, screen.height * 0.6, "the line is low on the screen")
        shot("end-closed")

        header.tap()
        XCTAssertTrue(last.waitForExistence(timeout: 3))
        pause(1)
        let lines = app.buttons.matching(NSPredicate(format: "label CONTAINS 'has the hours too'"))
        XCTAssertEqual(lines.count, 3)
        for line in (0..<lines.count).map(lines.element(boundBy:)) { expectClearOfTheBar(line, "each line") }
        XCTAssertTrue(header.isHittable, "and the header shows too")
        shot("end-open")
        let top = header.frame.minY
        pause(1)
        XCTAssertEqual(header.frame.minY, top, accuracy: 1, "nothing moves after it")

        header.tap()
        pause(1)
        XCTAssertFalse(last.exists)
        XCTAssertEqual(header.frame.minY, top, accuracy: 1, "closed, its line stays where it was tapped")
        shot("end-closed-again")

        header.tap()
        XCTAssertTrue(last.waitForExistence(timeout: 3))
        pause(1)
        XCTAssertEqual(header.frame.minY, top, accuracy: 1, "opened with room for all of it, the page stands still")
    }

    func testTheSectionItsSourcesAndTheirLines() {
        open("Harbour plan")
        let header = button("Incoming backlinks")
        XCTAssertTrue(header.waitForExistence(timeout: 15), "the section is there")
        pause(1)
        XCTAssertFalse(button("Collapse Boatyard").exists, "folded, no source shows")
        XCTAssertFalse(line("Send the").exists, "and no line of one")
        shot("closed")

        let top = header.frame.minY
        header.tap()
        XCTAssertTrue(button("Collapse Boatyard").waitForExistence(timeout: 3))
        pause(0.6)
        XCTAssertLessThanOrEqual(header.frame.minY, top + 1, "the page only comes up, for the lines the bar would cover")
        expectClearOfTheBar(line("Drew the first"), "the last line")
        shot("open")

        let row = button("Collapse Boatyard"), place = row.frame
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        let folded = button("Expand Boatyard")
        XCTAssertTrue(folded.waitForExistence(timeout: 3), "the row folds its source")
        pause(0.6)
        XCTAssertEqual(folded.frame.minY, place.minY, accuracy: 1, "and stays under the finger")
        XCTAssertFalse(line("Send the").exists, "its lines are gone")
        XCTAssertTrue(line("Six people").exists, "another source's stay")
        shot("one-folded")

        button("Backlinks options").tap()
        pause(0.6)
        shot("menu")
        button("Expand all").tap()
        XCTAssertTrue(line("Send the").waitForExistence(timeout: 3), "Expand all opens it again")
        pause(0.6)

        line("Send the").tap()
        let written = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Tide 40'")).firstMatch
        XCTAssertTrue(written.waitForExistence(timeout: 5), "the line opens its note")
        pause(1.2)
        XCTAssertLessThan(written.frame.minY, app.frame.height, "the note is on screen")
        shot("landed")
    }
}
