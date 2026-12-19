import XCTest

/// Replace in vault (Tauri's vault-replace dialog) on the real app: preview
/// counts the prose match and the protected ones, apply rewrites, Undo puts
/// the note back.
final class ReplaceFlowUITests: KoreFlowTestCase {
    func testReplaceInVaultPreviewsAppliesAndUndoes() {
        // CI seeds "Replace flow.md": the needle twice in prose, once in code
        // and once in a link address (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        app.menuBars.menuItems["Replace in Vault…"].click()

        let find = element(app, "replace.find")
        XCTAssertTrue(find.waitForExistence(timeout: 10), "the dialog opens")
        find.click()
        find.typeText("zebracornflow")
        element(app, "replace.with").click()
        element(app, "replace.with").typeText("unicornflow")
        element(app, "replace.preview").click()

        let summary = element(app, "replace.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "the preview counts the matches")
        let counted = summary.label + " " + (summary.value as? String ?? "")
        shot(app, "replace-preview")
        XCTAssertTrue(counted.contains("2 matches in 1 note"), "two prose matches in one note: \(counted)")
        XCTAssertTrue(counted.contains("2 protected"), "code and the link are protected: \(counted)")

        element(app, "replace.apply").click()
        let outcome = element(app, "replace.outcome")
        XCTAssertTrue(outcome.waitForExistence(timeout: 15), "the replace reports")
        XCTAssertTrue((outcome.label + " " + (outcome.value as? String ?? "")).contains("Replaced in 1 note"), "one note rewritten")
        shot(app, "replace-applied")

        // Previewing again finds no prose left, only the protected two.
        element(app, "replace.preview").click()
        let again = element(app, "replace.summary")
        let none = app.staticTexts["No matches."]
        XCTAssertTrue(again.waitForExistence(timeout: 10) || none.exists, "the second preview shows")
        if again.exists { XCTAssertTrue((again.label + " " + (again.value as? String ?? "")).contains("0 matches"), "nothing rewritable left") }

        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Undo last replace'")).firstMatch.click()
        let undone = element(app, "replace.outcome")
        let back = NSPredicate(format: "label BEGINSWITH 'Put back 1 note' OR value BEGINSWITH 'Put back 1 note'")
        let shown = XCTWaiter.wait(for: [expectation(for: back, evaluatedWith: undone)], timeout: 10) == .completed
        XCTAssertTrue(shown, "Undo puts the note back: \(undone.exists ? undone.label + " " + (undone.value as? String ?? "") : "no outcome")")
        shot(app, "replace-undone")
    }
}
