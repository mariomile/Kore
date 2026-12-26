import XCTest

/// A note that comes on screen takes what is typed next, with no click in it
/// first (Tauri's note-pane): a note picked in Quick Open left the letters nowhere.
final class PageArrivalFlowUITests: KoreFlowTestCase {
    /// The vault's note that holds `words`, once it is saved.
    private func file(holding words: String) -> String? {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        for _ in 0..<15 {
            let files = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } ?? []
            for path in files {
                if let text = try? String(contentsOfFile: vault + "/" + path, encoding: .utf8), text.contains(words) { return text }
            }
            sleep(1)
        }
        return nil
    }

    func testANoteFromQuickOpenTakesWhatIsTypedNext() {
        let app = launch()
        quickOpen(app, "Arrivalflow note")
        sleep(1)
        app.typeText(" typed at once")
        shot(app, "arrival-quick-open")
        XCTAssertEqual(file(holding: "typed at once"), "# Arrivalflow note typed at once\n\nThe body stays as it was.\n",
                       "the words go on from the title's end")
    }

    func testANewNoteTakesItsTitle() {
        let app = launch()
        app.typeKey("n", modifierFlags: .command)
        sleep(1)
        app.typeText("Arrivalnew title")
        shot(app, "arrival-new-note")
        XCTAssertTrue(file(holding: "Arrivalnew title")?.hasPrefix("# Arrivalnew title") == true, "the words are its title")
    }

    /// Back on a note that was written in, typing goes on where it stopped.
    func testANoteComeBackToGoesOnWhereItWasLeft() {
        let app = launch()
        quickOpen(app, "Arrivalflow return")
        sleep(1)
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText(" One.")
        quickOpen(app, "Keysflow source")
        sleep(1)
        app.typeKey("[", modifierFlags: .command)
        sleep(1)
        app.typeText(" Two.")
        XCTAssertNotNil(file(holding: "Left here. One. Two."), "the second word follows the first")
    }
}
