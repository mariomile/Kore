import XCTest

/// The speed log of real use, on the real app: the times of what a person
/// does reach its file, and none of their words do.
final class SpeedFlowUITests: KoreFlowTestCase {
    func testUseLeavesTimesAndNeverWords() throws {
        // Beside the vault, a new name each run: this process reads there but cannot delete.
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        let file = vault.deletingLastPathComponent().appendingPathComponent("speed-\(UUID().uuidString).json")
        let app = launch(["-KoreSpeedFile", file.path])
        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), "today opens ready to type")
        text.click()
        app.typeText("Quokkaword\r")
        sleep(3)
        quickOpen(app, "Project Atlas")
        sleep(2)
        for page in ["All Notes", "Tasks", "Graph"] {
            menu(app, page)
            sleep(2)
        }
        app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Quit'")).firstMatch.click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "Kore quits")

        let log = try String(contentsOf: file, encoding: .utf8)
        print("[e2e] speed log: \(log)")
        for action in ["launch", "launchList", "keystroke", "save", "search", "noteSmall", "pageAllNotes", "pageTasks", "pageGraph"] {
            XCTAssertTrue(log.contains("\"action\":\"\(action)\""), "\(action) was timed")
        }
        for word in ["quokka", "atlas", ".md", vault.lastPathComponent.lowercased()] {
            XCTAssertFalse(log.lowercased().contains(word), "“\(word)” is not in the speed log")
        }
    }
}
