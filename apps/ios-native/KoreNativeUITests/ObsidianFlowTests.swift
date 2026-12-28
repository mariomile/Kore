import XCTest

/// A vault kept in Obsidian: its bases open as tables, and Settings says what
/// Kore draws differently and what converting it would move, changing nothing.
final class ObsidianFlowTests: KoreFlowTestCase {
    func testAnObsidianVaultIsReadCheckedAndPreviewed() throws {
        try write("{\"folder\": \"Journal\", \"format\": \"DD-MM-YYYY\"}\n", to: ".obsidian/daily-notes.json")
        try write("{\"attachmentFolderPath\": \"Files\"}\n", to: ".obsidian/app.json")
        for day in ["01-12-2026", "02-12-2026"] { try write("# \(day)\n\nSowed the beds.\n", to: "Journal/\(day).md") }
        try write("---\ntags: [project]\n---\n# Harbour wall\n", to: "Harbour wall.md")
        try write("# Loose leaf\n\n```dataview\nLIST FROM #project\n```\n", to: "Loose leaf.md")
        try write("filters:\n  and:\n    - file.hasTag(\"project\")\nviews:\n  - type: table\n    name: Every project\n", to: "Boards/Projects.base")
        launch(theme: scheme)

        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch)
        tap(app.buttons["Folders"].firstMatch)
        tap(app.staticTexts["Boards"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'file.card' AND label CONTAINS 'Projects'")).firstMatch)
        let words = { (text: String) in self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        XCTAssertTrue(words("Every project").waitForExistence(timeout: 10), "the base opens on its view")
        XCTAssertTrue(words("Harbour wall").waitForExistence(timeout: 10), "with the note its filter picks")
        XCTAssertFalse(words("Loose leaf").exists, "and no other")
        shot("obsidian-base")

        try openSettings("Vault", row: "vault-card")
        tap(app.buttons["Check this vault"].firstMatch)
        XCTAssertTrue(app.buttons["Check again"].firstMatch.waitForExistence(timeout: 10), "every note is read")
        XCTAssertTrue(words("ataview").exists, "the plugin block is named")
        shot("obsidian-check")
        tap(app.buttons["convert-preview"].firstMatch)
        let days = words("2 daily notes move from Journal/DD-MM-YYYY to daily/YYYY-MM-DD.")
        XCTAssertTrue(days.waitForExistence(timeout: 10), "the preview says what would move")
        app.reveal(days)
        shot("obsidian-preview")
        XCTAssertNotNil(read("Journal/01-12-2026.md"), "and moves nothing")
        XCTAssertNil(read("daily/2026-12-01.md"))
    }
}
