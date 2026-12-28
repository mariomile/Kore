import XCTest

/// The Graph around one note, on the real app in light and dark: opened from
/// the note's menu it shows what is near, a click walks to a note and Back
/// returns, and a relation is added, seen in the file and taken back.
final class NearGraphPageFlowUITests: KoreFlowTestCase {
    private func file(_ note: String) -> String {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        return (try? String(contentsOfFile: "\(vault)/\(note).md", encoding: .utf8)) ?? ""
    }

    private func waits(_ why: String, until done: () -> Bool) {
        for _ in 0..<40 where !done() { usleep(250_000) }
        XCTAssertTrue(done(), why)
    }

    private func part(_ app: XCUIApplication, _ id: String, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    func testWalkingAroundANoteAndNamingARelation() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme, "-kore.mac.localGraph.depth", "1",
                              "-kore.mac.localGraph.tags", "NO", "-kore.mac.graphDaily", "NO"]), home = "Atlasflow \(theme)"
            quickOpen(app, home)
            app.buttons["More"].firstMatch.click()
            app.popovers.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Graph'")).firstMatch.click()
            XCTAssertTrue(part(app, "graph.center", home).waitForExistence(timeout: 30), "the note is at the centre")
            for near in ["Adaflow", "Callflow", "Guideflow"] {
                XCTAssertTrue(part(app, "graph.dot", "\(near) \(theme)").waitForExistence(timeout: 10), "\(near) is on the map")
                XCTAssertTrue(part(app, "graph.row", "\(near) \(theme)").exists, "and in the list")
            }
            XCTAssertTrue(part(app, "graph.row", "Unwritten \(theme), no note yet").exists, "a link with no note says so")
            for relation in ["Owner", "In this project"] { XCTAssertTrue(app.buttons["\(relation): add another"].firstMatch.exists, "\(relation) names its row") }
            sleep(1)
            shot(app, "graph-near-\(theme)")

            // Named from the list, seen in the file, taken back.
            let before = file(home)
            element(app, "graph.add").click()
            let field = app.popovers.textFields.firstMatch, row = app.popovers.descendants(matching: .any).matching(identifier: "picker.row").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Add relation asks its name")
            field.typeText("sponsor")
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            shot(app, "graph-relation-\(theme)")
            field.typeText("\r")
            let which = app.popovers.textFields["Sponsor: which note?"].firstMatch
            XCTAssertTrue(which.waitForExistence(timeout: 10), "then which note")
            which.typeText("Cityflow \(theme)")
            sleep(1)
            shot(app, "graph-note-\(theme)")
            which.typeText("\r")
            waits("the relation is in the note's properties") { self.file(home).contains("sponsor") && self.file(home).contains("[[Cityflow \(theme)]]") }
            XCTAssertTrue(app.buttons["Sponsor: add another"].firstMatch.waitForExistence(timeout: 10), "and in the list")
            sleep(1)
            shot(app, "graph-added-\(theme)")
            element(app, "notice.undo").click()
            waits("Undo leaves the note as it was") { self.file(home) == before }

            // A click walks, Back returns, and the way to the whole vault is one click.
            part(app, "graph.dot", "Adaflow \(theme)").click()
            XCTAssertTrue(part(app, "graph.center", "Adaflow \(theme)").waitForExistence(timeout: 10), "the note clicked goes to the centre")
            XCTAssertTrue(part(app, "graph.dot", "Cityflow \(theme)").waitForExistence(timeout: 10), "with what is near it")
            sleep(1)
            shot(app, "graph-walked-\(theme)")
            menu(app, "Back")
            XCTAssertTrue(part(app, "graph.center", home).waitForExistence(timeout: 10), "Back walks back")
            element(app, "graph.whole").click()
            XCTAssertTrue(element(app, "graph.legend").waitForExistence(timeout: 15), "the whole vault, with its colours")
            sleep(2)
            shot(app, "graph-whole-\(theme)")
            app.terminate()
        }
    }
}
