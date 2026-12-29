import XCTest

/// The Graph of a whole vault, on the real app in light and dark: its notes
/// in groups, a way into a group, a line between two and a note, the notes
/// nothing leads to, and the same places when it opens again.
final class GraphMapFlowUITests: KoreFlowTestCase {
    private func open(_ theme: String, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(["-kore.mac.theme", theme, "-kore.mac.graphDaily", "NO"] + extra, vault: "KORE_UITEST_MAP_VAULT")
        element(app, "sidebar.nav.Graph").click()
        XCTAssertTrue(element(app, "graph.map").waitForExistence(timeout: 30), "the vault's map shows")
        return app
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        element(app, "graph.panel").descendants(matching: .button).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func isOpen(_ app: XCUIApplication, _ title: String) -> Bool {
        words(title, in: element(app, "graph.panel")).waitForExistence(timeout: 10)
    }

    private func words(_ name: String, in parent: XCUIElement) -> XCUIElement {
        parent.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
    }

    private func find(_ app: XCUIApplication, _ words: String, shot name: String? = nil) {
        element(app, "graph.goto").click()
        let field = app.popovers.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the search opens")
        field.typeText(words)
        XCTAssertTrue(app.popovers.descendants(matching: .any).matching(identifier: "picker.row").firstMatch.waitForExistence(timeout: 5))
        if let name { shot(app, name) }
        field.typeText("\r")
        sleep(1)
    }

    func testGoingIntoAGroupAndBack() {
        for theme in ["light", "dark"] {
            let app = open(theme)
            sleep(2)
            shot(app, "graph-map-\(theme)")

            find(app, "Harbor", shot: "graph-map-find-\(theme)")
            XCTAssertTrue(isOpen(app, "Harbor"), "a group found by name opens")
            XCTAssertTrue(row(app, "Orchard").exists, "with the groups its links reach")
            shot(app, "graph-map-group-\(theme)")

            let linked = words("Orchard", in: element(app, "graph.panel"))
            for _ in 0..<10 where !linked.isHittable { element(app, "graph.panel").scroll(byDeltaX: 0, deltaY: -60) }
            linked.click()
            XCTAssertTrue(isOpen(app, "Harbor and Orchard"), "a linked group opens what is between the two")
            sleep(1)
            shot(app, "graph-map-pair-\(theme)")
            menu(app, "Back")
            XCTAssertTrue(isOpen(app, "Harbor"), "Back goes to the group")
            element(app, "graph.whole").click()
            XCTAssertTrue(element(app, "graph.panel").waitForNonExistence(timeout: 10), "and the breadcrumb to the whole vault")

            element(app, "graph.unlinked").click()
            XCTAssertTrue(isOpen(app, "Unlinked notes"))
            XCTAssertTrue(element(app, "graph.idea").waitForExistence(timeout: 20), "Kore has an idea for a note that names another")
            XCTAssertTrue(row(app, "Winter list").exists, "a name with no note yet is listed")
            sleep(1)
            shot(app, "graph-map-unlinked-\(theme)")
            element(app, "graph.fit").click()
            XCTAssertTrue(element(app, "graph.panel").waitForNonExistence(timeout: 10), "Show everything leaves it")
            app.terminate()
        }
    }

    /// The narrowest pane a split makes: every word there is whole, and none is under a button.
    func testANarrowPaneCutsNothing() {
        for theme in ["light", "dark"] {
            // The smallest window, 760, has no room for two panes beside the sidebar.
            let app = open(theme, ["-KoreWindowSize", "800x560", "-kore.mac.sidebarWidth", "260"])
            menu(app, "Split Right")
            sleep(2)
            shot(app, "graph-map-narrow-\(theme)")
            let map = element(app, "graph.map").frame, names = element(app, "graph.legend").buttons.allElementsBoundByIndex
            XCTAssertLessThan(map.width, 320, "the pane is a narrow one")
            XCTAssertFalse(names.isEmpty, "the legend shows")
            for name in names {
                XCTAssertTrue(map.insetBy(dx: -1, dy: -1).contains(name.frame), "\(name.label) is inside the pane")
                for button in ["graph.unlinked", "graph.fit"] {
                    XCTAssertFalse(name.frame.intersects(element(app, button).frame), "\(name.label) is clear of \(button)")
                }
            }
            find(app, "Harbor")
            XCTAssertTrue(isOpen(app, "Harbor"))
            shot(app, "graph-map-narrow-group-\(theme)")
            app.terminate()
        }
    }

    func testTheKeysAndANoteAtTheCentre() {
        let app = open("light"), map = element(app, "graph.map")
        sleep(2)
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.02)).click()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(map.label.hasSuffix(" notes"), "an arrow lights a group and says which")
        shot(app, "graph-map-keys")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element(app, "graph.panel").waitForExistence(timeout: 10), "Return goes into it")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "graph.panel").waitForNonExistence(timeout: 10), "Escape comes back out")

        element(app, "graph.options").click()
        let folder = words("Folder", in: app.popovers.firstMatch)
        XCTAssertTrue(folder.waitForExistence(timeout: 10), "the colours can stand for folders")
        folder.click()
        sleep(1)
        shot(app, "graph-map-folders")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(words("Museum", in: element(app, "graph.legend")).waitForExistence(timeout: 10), "and the legend says which")

        find(app, "Harbor 7")
        XCTAssertTrue(element(app, "graph.center").waitForExistence(timeout: 15), "a note goes to the centre of its own map")
        element(app, "graph.group").click()
        XCTAssertTrue(isOpen(app, "Harbor"), "its group is one step back")
        app.terminate()
    }
}
