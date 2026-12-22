import XCTest

/// Moving from the Kore app (Tauri): its vault backup restores in Settings >
/// Sync > Backup as a new vault, through the same two panels a person uses;
/// the backup's note opens and its saved chat is in the chat list with its
/// answer, its automation paused in Settings.
final class BackupRestoreFlowUITests: RetirementFlowTestCase {
    func testAKoreAppBackupRestoresAsANewVaultWithItsChat() {
        proves = ("backup-restore", "restores a Tauri backup archive (notes, chats, settings)")
        alsoProves = [("chat-history-import", "shows the chats from the Tauri backup")]
        let env = ProcessInfo.processInfo.environment
        let archive = env["KORE_UITEST_TAURI_BACKUP"] ?? "", parent = env["KORE_UITEST_RESTORE_INTO"] ?? ""
        XCTAssertFalse(archive.isEmpty || parent.isEmpty, "KORE_UITEST_TAURI_BACKUP and KORE_UITEST_RESTORE_INTO name the fixture")
        for dark in [false, true] { check(dark: dark, archive: archive, parent: parent) }
    }

    private func check(dark: Bool, archive: String, parent: String) {
        let suffix = dark ? "-dark" : "-light"
        let app = launch(["-kore.mac.theme", dark ? "dark" : "light"])
        menu(app, "Settings…")
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Sync' OR value == 'Sync'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "Settings opens")
        page.click()
        let restore = app.buttons["Restore backup…"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "Backup offers a restore")
        restore.click()
        choose(app, archive, button: "Open")
        choose(app, parent, button: "Restore Here")

        let done = app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Restored to' OR label BEGINSWITH 'Restored to'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 20), "the restore says where the vault went")
        let said = (done.value as? String) ?? done.label
        XCTAssertTrue(said.contains("marioverse") && said.contains("automations are paused"), "it names the new vault and the paused automation: \(said)")
        shot(app, "backup-restored" + suffix)
        app.typeKey(.escape, modifierFlags: [])

        quickOpen(app, "Restored from the Kore app")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'came back from a Kore app backup'")).firstMatch.waitForExistence(timeout: 10),
                      "the backup's note opens in the restored vault")

        menu(app, "Chat")
        let chats = app.buttons["Chats"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 10), "the chat page lists past chats")
        chats.click()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Budget from the Kore app'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the Kore app's chat is in the list")
        shot(app, "backup-restored-chats" + suffix)
        row.click()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'About 1,200 euros' OR label CONTAINS 'About 1,200 euros'")).firstMatch.waitForExistence(timeout: 10),
                      "its answer comes back")
        shot(app, "backup-restored-chat" + suffix)
        app.terminate()
    }

    /// Picks `path` in the open panel showing now: Go to Folder, then its button.
    private func choose(_ app: XCUIApplication, _ path: String, button: String) {
        let pick = app.buttons[button].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 10), "the panel shows \(button)")
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(path + "\r")
        sleep(2)
        XCTAssertTrue(pick.isEnabled, "\(path) can be picked")
        pick.click()
        sleep(1)
    }
}
