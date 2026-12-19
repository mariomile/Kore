import XCTest

/// Bases (Tauri's bases-index.tsx) on the real app: the palette's Bases
/// lists the vault's `.base` files and a row opens its base page.
final class BasesFlowUITests: KoreFlowTestCase {
    func testBasesListsTheVaultsBasesAndOpensOne() {
        // CI seeds "Project base.base" (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10), "Quick Open shows")
        app.typeText(">Bases")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(app.staticTexts["Obsidian bases in this vault, shown live over your notes."].waitForExistence(timeout: 15), "the Bases page opens")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Project base'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the seeded base is listed")
        shot(app, "bases-index")
        row.click()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Every project' OR value == 'Every project'")).firstMatch.waitForExistence(timeout: 15), "the base page opens on its view")
        shot(app, "bases-open")
    }
}
