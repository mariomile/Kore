import XCTest

/// Back history (Tauri iPhone's long-press on back): a long press on the
/// note's back button lists every screen behind it, and picking one goes
/// straight there. Native has no forward stack, so there is no forward menu.
/// Run on ci/make-vault.py's vault with KORE_VAULT (and KORE_SHOTS).
final class BackHistoryTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    /// Opens `title` from the shown note's incoming backlinks, at its foot.
    private func follow(_ title: String) {
        // The section starts closed, its header line alone.
        let isRow = NSPredicate(format: "label ENDSWITH %@", "references from \(title)")
        if !app.buttons.matching(isRow).allElementsBoundByIndex.contains(where: \.isHittable) {
            let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Incoming backlink'")).allElementsBoundByIndex.first(where: \.isHittable)
            header?.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        // The backlink row: the one beside its references toggle (other
        // tabs keep buttons with the same title in the tree).
        let toggles = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Collapse references from \(title)", "Expand references from \(title)")).allElementsBoundByIndex.filter(\.isHittable)
        let row = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            .first { candidate in toggles.contains { abs($0.frame.midY - candidate.frame.midY) < 2 } }
        guard let row else {
            try? app.debugDescription.write(toFile: (env["KORE_SHOTS"] ?? "/tmp") + "/dump.txt", atomically: true, encoding: .utf8)
            return XCTFail("\(title) links here")
        }
        row.tap()
        Thread.sleep(forTimeInterval: 1.5)
    }

    func testLongPressOnBackListsTheWayBackAndJumpsThere() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        let opened = app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 10)
        if !opened { shot("launch"); try? app.debugDescription.write(toFile: (env["KORE_SHOTS"] ?? "/tmp") + "/dump.txt", atomically: true, encoding: .utf8) }
        XCTAssertTrue(opened, "Atlas opened")
        Thread.sleep(forTimeInterval: 1)

        // Atlas -> Ada -> Atlas, each through the backlinks at the note's foot.
        follow("Ada Lovelace")
        follow("Project Atlas")
        Thread.sleep(forTimeInterval: 1)

        let back = app.buttons["back-history"].firstMatch
        XCTAssertTrue(back.exists, "the note has a back button")
        back.press(forDuration: 1.0)
        Thread.sleep(forTimeInterval: 0.5)
        let adaRow = app.buttons.matching(NSPredicate(format: "label == %@", "Ada Lovelace")).firstMatch
        XCTAssertTrue(adaRow.waitForExistence(timeout: 3), "the back menu lists Ada")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Project Atlas")).firstMatch.exists, "and the first Atlas behind it")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Notes")).firstMatch.exists, "and the Notes list it started from")
        shot("back-history")

        // Picking the oldest note goes straight there, two screens back.
        app.buttons.matching(NSPredicate(format: "label == %@", "Project Atlas")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        // One screen back from the first Atlas is the Notes list: Ada is gone.
        let backAgain = app.buttons.matching(identifier: "back-history").allElementsBoundByIndex.last { $0.isHittable } ?? back
        backAgain.tap()
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForNonExistence(timeout: 3), "back from the first Atlas is the list")
    }
}
