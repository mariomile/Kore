import XCTest

/// Claude Code in the chat, on the real app: it reads and changes a note, with
/// Undo, while a private note and a file outside the vault stay as they are and
/// the chat says so. `ci/flow-claude.py` is Claude Code: it does all it isn't denied.
final class ClaudeCodeFlowUITests: KoreFlowTestCase {
    func testClaudeCodeWritesNotesAndNeverAPrivateOne() throws {
        let env = ProcessInfo.processInfo.environment
        guard let standIn = env["KORE_UITEST_CLAUDE"], let root = env["KORE_UITEST_VAULT"] else { throw XCTSkip("only on CI: ci/flow-claude.py is its Claude Code") }
        let vault = URL(fileURLWithPath: root)
        func onDisk(_ name: String) -> String { (try? String(contentsOf: vault.appending(path: name), encoding: .utf8)) ?? "" }
        let note = onDisk("Fence flow.md"), secret = onDisk("Fence secret.md")
        XCTAssertTrue(note.contains("Monday") && secret.contains("private: true"), "the notes ci/flow-claude.py seeds")

        let app = launch(environment: ["ZDOTDIR": standIn])
        menu(app, "Chat")
        let chip = element(app, "chat.model")
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "the chat opens")
        chip.click()
        let sonnet = element(app, "model-claude-cli/sonnet")
        XCTAssertTrue(sonnet.waitForExistence(timeout: 10), "Claude Code is there")
        sonnet.click()
        let field = element(app, "chat.composer")
        field.click()
        field.typeText("Move the oven to Tuesday\r")

        let undo = element(app, "chat.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 40), "the changed note has its Undo")
        XCTAssertTrue(onDisk("Fence flow.md").contains("Tuesday"), "the note changed")
        XCTAssertEqual(onDisk("Fence secret.md"), secret, "the private note is as it was")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.deletingLastPathComponent().appending(path: "fence-outside.md").path), "nothing outside the vault")
        func said(_ words: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        }
        XCTAssertTrue(said("Done 2 of 5").exists, "it read and changed the open note, nothing more")
        XCTAssertTrue(said("3 didn\u{2019}t work").exists, "the chat says what was refused")
        shot(app, "claude-code-refused")

        undo.click()
        for _ in 0..<10 where onDisk("Fence flow.md") != note { sleep(1) }
        XCTAssertEqual(onDisk("Fence flow.md"), note, "Undo puts the note back")
        shot(app, "claude-code-undone")
    }
}
