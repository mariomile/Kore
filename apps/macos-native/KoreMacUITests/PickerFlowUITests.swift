import XCTest

/// Kore's pickers, not system menus (Mario 2026-12-20, "questi vanno fatti
/// per bene con il nostro design system, come tauri"): Add tag and a select
/// value open a search with the choices under it, and the tab strip's +
/// asks what the new tab opens.
final class PickerFlowUITests: KoreFlowTestCase {
    func testAddTagOpensThePickerAndCreatesATypedTag() {
        let app = launch()
        quickOpen(app, "Compass")
        let add = app.buttons["Add tag"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the note's tags have their +")
        add.click()
        let field = app.popovers.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Add tag opens Kore's picker, a search field first")
        XCTAssertEqual(app.menus.count, 0, "no system menu")
        shot(app, "picker-tags")
        field.typeText("roadmap")
        let create = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
            .matching(NSPredicate(format: "label == 'Create #roadmap'")).firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5), "a typed name offers Create #roadmap")
        shot(app, "picker-tags-create")
        field.typeText("\r")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the pick closes the picker")
        XCTAssertTrue(app.staticTexts["roadmap"].firstMatch.waitForExistence(timeout: 10), "the note carries #roadmap")
    }

    func testASelectValueOpensItsOptionsInColour() {
        let app = launch()
        quickOpen(app, "Compass")
        let priority = app.buttons["Priority"].firstMatch
        XCTAssertTrue(priority.waitForExistence(timeout: 15), "the note shows its Priority")
        priority.click()
        let rows = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the value opens Kore's option picker")
        let labels = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(["Low", "Medium", "High"].allSatisfy(labels.contains), "the type's options are listed: \(labels)")
        shot(app, "picker-select")
        rows.matching(NSPredicate(format: "label == 'High'")).firstMatch.click()
        XCTAssertTrue(app.staticTexts["High"].firstMatch.waitForExistence(timeout: 10), "the pick is the note's Priority")
    }

    func testTheTabStripPlusAsksWhatTheTabOpens() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        let plus = element(app, "tabs.new")
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "the tab strip has its +")
        plus.click()
        let rows = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the + opens a picker")
        let labels = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels, ["Today", "Chat", "Notes", "Tasks", "Graph", "Canvases"], "the kinds a tab opens on")
        shot(app, "picker-new-tab")
        rows.matching(NSPredicate(format: "label == 'Canvases'")).firstMatch.click()
        XCTAssertTrue(app.staticTexts["New canvas"].firstMatch.waitForExistence(timeout: 15), "the new tab opens on Canvases")
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(tabs.contains("Canvases"), "a Canvases tab is on the strip: \(tabs)")
    }
}
