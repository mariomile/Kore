import XCTest

/// The fields a typed note has beyond its type: closed in one line, added to
/// the type, taken out of the note, hidden for the type, each with Undo; the
/// type's own "Add a property"; and Edit type's list of what its notes hold.
/// It writes a small vault of its own beside `KORE_VAULT`.
final class FieldsOutsideTypeFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var vault: String { (env["KORE_VAULT"] ?? "/nonexistent") + "-outside" }

    private static let type = """
    ---
    kore: tag
    icon: icon:user
    properties:
      - name: Company
        key: company
        type: text
      - name: Email
        key: email
        type: email
      - name: Phone
        key: phone
        type: phone
      - name: Birthday
        key: birthday
        type: date
    ---
    # Crew

    """
    private static let note = """
    ---
    tags: [crew]
    company: Studio Quay
    description: Met at the harbour, looks after the signs on the new pier.
    status: backlog
    category: other
    ---
    # Robin Vale

    Asks for the drawings in spring.

    """

    override func setUpWithError() throws {
        continueAfterFailure = false
        try? FileManager.default.removeItem(atPath: vault)
        try FileManager.default.createDirectory(atPath: vault + "/tags", withIntermediateDirectories: true)
        try write(Self.type, "tags/crew.md")
        try write(Self.note, "Robin Vale.md")
        for (index, status) in ["backlog", "backlog", "active", "active"].enumerated() {
            try write("---\ntags: [crew]\nstatus: \(status)\n---\n# Hand \(index + 1)\n\nOn the pier.\n", "Hand \(index + 1).md")
        }
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: vault) }

    private func write(_ text: String, _ path: String) throws { try text.write(toFile: "\(vault)/\(path)", atomically: true, encoding: .utf8) }
    private func file(_ path: String) -> String { (try? String(contentsOfFile: "\(vault)/\(path)", encoding: .utf8)) ?? "" }
    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/outside-\(tag)-\(scheme).png"))
    }

    private func waits(_ why: String, until done: () -> Bool) {
        for _ in 0..<40 where !done() { usleep(250_000) }
        XCTAssertTrue(done(), why)
    }

    /// The notice is up for five seconds, and a slow Mac spends most of them
    /// on two looks at the page: only a file is read before Undo.
    private func undo(_ notice: String) {
        XCTAssertTrue(app.staticTexts[notice].firstMatch.waitForExistence(timeout: 5), "a notice says “\(notice)”")
        button("Undo").tap()
    }

    private func openNote() {
        app.open(URL(string: "korenative://open?path=Robin%20Vale.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let summary = button("properties-summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 6))
        summary.tap()
    }

    func testFieldsOutsideTheTypeCloseJoinLeaveAndHide() {
        openNote()
        let loose = button("3 not in Crew")
        XCTAssertTrue(loose.waitForExistence(timeout: 5), "the note's own fields close in one line")
        XCTAssertTrue(button("3 empty").exists, "beside the type's empty ones")
        XCTAssertFalse(button("status, backlog").exists)
        XCTAssertGreaterThanOrEqual(loose.frame.height, 44)
        shot("closed")
        let before = file("Robin Vale.md"), type = file("tags/crew.md")

        loose.tap()
        let plus = button("Add status to the type")
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the line opens under itself")
        XCTAssertGreaterThanOrEqual(plus.frame.width, 44)
        shot("open")

        // Into the type: only the type's note is written.
        plus.tap()
        button("Add to all Crew notes").tap()
        waits("the type declares it as a choice") { self.file("tags/crew.md").contains("key: status") && self.file("tags/crew.md").contains("type: select") }
        undo("status is now on every Crew note")
        XCTAssertTrue(loose.waitForExistence(timeout: 5), "Undo takes it back out")
        waits("the type is as it was") { self.file("tags/crew.md") == type }
        XCTAssertEqual(file("Robin Vale.md"), before, "the note never changed")

        // Out of this note.
        button("Add category to the type").tap()
        button("Remove from this note").tap()
        waits("the field is gone from the file") { !self.file("Robin Vale.md").contains("category") }
        undo("category removed from this note")
        waits("Undo puts the note back as it was") { self.file("Robin Vale.md") == before }

        // Hidden for the type.
        button("Company").tap()
        button("Hide in Crew notes").tap()
        waits("only for this type") { self.file(".kore.json").contains("hiddenInType") }
        undo("Company hidden in Crew notes")
        XCTAssertTrue(button("3 empty").waitForExistence(timeout: 5), "Undo shows it again")

        // Both kept: where the two fields stand on the page.
        button("Add status to the type").tap()
        button("Add to all Crew notes").tap()
        XCTAssertTrue(button("2 not in Crew").waitForExistence(timeout: 5), "status left the line")
        shot("joined")
        button("Company").tap()
        button("Hide in Crew notes").tap()
        XCTAssertTrue(button("4 empty or hidden").waitForExistence(timeout: 5), "it folds with the empty ones")
        shot("hidden")
    }

    func testANewPropertyJoinsTheType() {
        openNote()
        XCTAssertTrue(button("add-property").waitForExistence(timeout: 5))
        button("add-property").tap()
        XCTAssertTrue(app.navigationBars["New property in Crew"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Every Crew note gets it."].exists)
        XCTAssertTrue(app.staticTexts["Already in this note"].exists, "the note's own fields are one tap away")
        shot("add")
        app.typeText("Company")
        XCTAssertTrue(app.staticTexts["Crew already has Company."].waitForExistence(timeout: 3), "a name in use says so")
        XCTAssertFalse(button("Add").isEnabled)
        app.typeText(" size\n")
        waits("the type has the new field") { self.file("tags/crew.md").contains("key: company-size") }
        let page = app.navigationBars["Company size"]
        XCTAssertTrue(page.waitForExistence(timeout: 5), "its editor opens to fill it in")
        app.typeText("12")
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "value == '12'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 3), "what is typed lands in the editor")
        // The keyboard lifts the sheet to its full height, and a swipe may
        // only bring it back to half. The value is written as it closes.
        for _ in 0..<3 {
            app.swipeDown(velocity: .fast)
            if page.waitForNonExistence(timeout: 1.5) { break }
        }
        XCTAssertFalse(page.exists, "the sheet closes")
        waits("the value is in this note") { self.file("Robin Vale.md").contains("company-size: ") }
        XCTAssertTrue(file("Robin Vale.md").contains("status: backlog"))
    }

    func testEditTypeListsWhatItsNotesHold() {
        button("Notes").tap()
        let crew = app.buttons.matching(NSPredicate(format: "label == 'Crew' OR label BEGINSWITH 'Crew, '")).firstMatch
        XCTAssertTrue(crew.waitForExistence(timeout: 5))
        crew.tap()
        XCTAssertTrue(button("Crew settings").waitForExistence(timeout: 5))
        button("Crew settings").tap()
        button("Edit Crew type").tap()
        let add = button("Add status to Crew")
        for _ in 0..<5 where !(add.exists && add.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.waitForExistence(timeout: 5), "status is found in the type's notes")
        XCTAssertEqual(add.value as? String, "In 5 notes \u{00B7} backlog, active")
        shot("edit-type")
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 5), "added, it is a property of the draft")
        XCTAssertFalse(file("tags/crew.md").contains("status"), "nothing is written before Save")
        app.buttons["type-save"].firstMatch.tap()
        waits("Save writes the type") { self.file("tags/crew.md").contains("key: status") }
    }
}
