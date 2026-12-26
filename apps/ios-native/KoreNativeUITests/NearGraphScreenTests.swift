import XCTest

/// The Graph around one note, on a vault of its own: a tap walks to a note
/// and the arrow goes back one step, and a relation is added, seen in the
/// file and taken back. Run with KORE_SHOTS and KORE_SCHEME for the pictures.
final class NearGraphScreenTests: XCTestCase {
    private let app = XCUIApplication()
    private let vault = FileManager.default.temporaryDirectory.appendingPathComponent("graph-\(UUID().uuidString)")
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        var notes = [
            "Harbour plan": "---\nowner: \"[[Ada Marsh]]\"\n---\n# Harbour plan\n\nWhere the boats go this winter, after the [[Tide log]] and before the [[Spring plan]].\n",
            "Ada Marsh": "# Ada Marsh\n\nRuns the [[Boatyard]].\n",
            "Boatyard": "# Boatyard\n\nTwo cranes and a crew of six.\n",
            "Tide log": "# Tide log\n\nHigh water, every day.\n",
            "Lonely rock": "# Lonely rock\n\nNobody lands here.\n",
        ]
        for number in 1...8 { notes["Winter call \(number)"] = "---\nproject: \"[[Harbour plan]]\"\n---\n# Winter call \(number)\n\nWhat was said.\n" }
        for (name, text) in notes { try text.write(to: vault.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8) }
    }

    override func tearDown() {
        app.terminate()
        try? FileManager.default.removeItem(at: vault)
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/graph-\(name)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func button(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
    private func part(_ id: String, _ label: String) -> XCUIElement {
        app.buttons.matching(identifier: id).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }
    private func text(of note: String) -> String { (try? String(contentsOf: vault.appendingPathComponent("\(note).md"), encoding: .utf8)) ?? "" }
    private func waits(_ why: String, until done: () -> Bool) {
        for _ in 0..<40 where !done() { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertTrue(done(), why)
    }

    private func openGraph(of note: String) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light",
                               "-kore.graph.twoSteps", "NO", "-kore.graph.tags", "NO", "-kore.graph.daily", "NO"]
        app.launch()
        app.open(URL(string: "korenative://open?path=\(note.replacingOccurrences(of: " ", with: "%20")).md")!)
        let menu = button("Note actions")
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "the note opens")
        menu.tap()
        XCTAssertTrue(button("Graph").waitForExistence(timeout: 5), "its menu has the Graph")
        button("Graph").tap()
        XCTAssertTrue(part("graph.center", note).waitForExistence(timeout: 10), "the note is at the centre")
    }

    func testWalkingAroundANoteAndBack() {
        openGraph(of: "Harbour plan")
        XCTAssertTrue(part("graph.dot", "Ada Marsh").exists, "its owner is on the map")
        XCTAssertTrue(button("Owner: add another").exists, "and in the list, under its relation")
        XCTAssertTrue(button("In this project: add another").exists, "the relation others have with it is turned around")
        shot("near")
        app.swipeUp()
        XCTAssertTrue(button("Show 3 more").waitForExistence(timeout: 3), "a long group shows its first five")
        shot("list")
        app.swipeDown()

        part("graph.dot", "Ada Marsh").tap()
        XCTAssertTrue(part("graph.center", "Ada Marsh").waitForExistence(timeout: 5), "the note tapped goes to the centre")
        XCTAssertTrue(part("graph.dot", "Boatyard").waitForExistence(timeout: 5), "with what is near it")
        shot("walked")
        app.buttons["graph.back"].firstMatch.tap()
        XCTAssertTrue(part("graph.center", "Harbour plan").waitForExistence(timeout: 5), "the arrow goes back one step")
        app.buttons["graph.back"].firstMatch.tap()
        XCTAssertTrue(button("Note actions").waitForExistence(timeout: 5), "then back to the note")
    }

    func testARelationIsAddedAndTakenBack() {
        openGraph(of: "Lonely rock")
        XCTAssertTrue(app.staticTexts["No links yet"].firstMatch.exists, "a note alone says so")
        shot("alone")
        let before = text(of: "Lonely rock")
        app.buttons["graph.add"].firstMatch.tap()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Relation name'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Add relation asks its name")
        shot("relation")
        field.typeText("owner")
        button("Owner").tap()
        let which = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Which note?'")).firstMatch
        XCTAssertTrue(which.waitForExistence(timeout: 5), "then which note")
        which.typeText("Ada")
        let found = app.buttons.matching(identifier: "relation.row").firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5))
        shot("note")
        found.tap()
        waits("the relation is in the note's properties") { self.text(of: "Lonely rock").contains("owner") && self.text(of: "Lonely rock").contains("[[Ada Marsh]]") }
        XCTAssertTrue(part("graph.dot", "Ada Marsh").waitForExistence(timeout: 5), "and on the map")
        shot("added")
        button("Undo").tap()
        waits("Undo leaves the note as it was") { self.text(of: "Lonely rock") == before }
    }
}
