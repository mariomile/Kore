import XCTest

/// The type editor on the iPhone (Tauri's TagConfigSheet, #930): a type's
/// gear opens it, Add property makes a relation, its Target lists "Any note"
/// first and then only types, never plain tags, and Save writes the
/// definition note. Run on bench/make-types-vault.py's vault (it writes
/// `tags/person.md`):
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TypeEditorTests
final class TypeEditorTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    private func id(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private var definition: String {
        (try? String(contentsOfFile: vault + "/tags/person.md", encoding: .utf8)) ?? ""
    }

    /// The next test finds the Person type as the vault came with it.
    private func putPersonBackAfterwards() {
        let note = URL(fileURLWithPath: vault + "/tags/person.md"), before = definition
        addTeardownBlock { try before.write(to: note, atomically: true, encoding: .utf8) }
    }

    /// The Icon sheet closes with the X on the right and changes nothing;
    /// Remove icon stands under the search, away from it, only while the
    /// type has an icon.
    func testTheIconSheetClosesOnTheRightAndRemovesUnderTheSearch() {
        row("Person").tap()
        p(1.2)
        app.buttons["Person settings"].firstMatch.tap()
        p(0.6)
        app.buttons["Edit Person type"].firstMatch.tap()
        XCTAssertTrue(id("type-icon").waitForExistence(timeout: 4))
        id("type-icon").tap()
        let remove = id("type-icon-remove"), search = app.textFields["Search icons"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 4), "Person has an icon to remove")
        p(0.8)
        shot("type-icon-set")
        let bar = app.navigationBars["Icon"], close = bar.buttons["Close"]
        XCTAssertFalse(bar.buttons["Remove icon"].exists, "the X is alone in the bar")
        XCTAssertGreaterThan(close.frame.minX, bar.frame.midX, "the X is on the right")
        XCTAssertGreaterThan(remove.frame.minY, search.frame.maxY, "Remove icon is under the search")
        XCTAssertGreaterThanOrEqual(remove.frame.height, 44)

        close.tap()
        p(0.8)
        id("type-icon").tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 4), "closing kept the icon")
        remove.tap()
        p(0.8)
        id("type-icon").tap()
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        XCTAssertFalse(remove.exists, "nothing left to remove")
        p(0.8)
        shot("type-icon-none")
        app.navigationBars["Icon"].buttons["Close"].tap()
        p(0.8)

        let before = definition
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Discard"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["Discard"].firstMatch.tap()
        p(1)
        XCTAssertEqual(definition, before, "nothing written")
    }

    /// The types X and Readwise carry their logos with no icon in their notes;
    /// another icon wins, and Remove icon gives the logo back.
    func testXAndReadwiseCarryTheirLogos() throws {
        let root = URL(fileURLWithPath: vault), fm = FileManager.default
        let files = ["tags/x.md": "---\nkore: tag\n---\n", "tags/readwise.md": "---\nkore: tag\n---\n",
                     "Lantern post.md": "---\ntags: [x]\n---\n# Lantern post\nA map should work before the first bar of signal.\n",
                     "Lantern book.md": "---\ntags: [readwise]\n---\n# Lantern book\nA path is a decision many people made slowly.\n"]
        addTeardownBlock { for path in files.keys { try? fm.removeItem(at: root.appendingPathComponent(path)) } }
        for (path, text) in files { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Notes"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(row("Readwise").waitForExistence(timeout: 6), "the home lists the types")
        p(1)
        shot("type-logos-home")
        row("X").tap()
        p(1.2)
        shot("type-logos-page")
        app.buttons["X settings"].firstMatch.tap()
        p(0.6)
        app.buttons["Edit X type"].firstMatch.tap()
        XCTAssertTrue(id("type-icon").waitForExistence(timeout: 4))
        id("type-icon").tap()
        let logo = app.buttons["x"].firstMatch, remove = id("type-icon-remove")
        XCTAssertTrue(logo.waitForExistence(timeout: 4), "the logo is in the picker")
        XCTAssertTrue(logo.isSelected, "and is the icon the type has")
        XCTAssertFalse(remove.exists, "no icon of its own to remove")
        p(0.8)
        shot("type-logos-picker")
        app.buttons["folder"].firstMatch.tap()
        p(0.8)
        id("type-icon").tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 4), "a chosen icon can be removed")
        remove.tap()
        p(0.8)
        id("type-icon").tap()
        XCTAssertTrue(logo.waitForExistence(timeout: 4))
        XCTAssertTrue(logo.isSelected, "Remove icon gives the logo back")
    }

    func testAddARelationWhoseTargetListsOnlyTypes() {
        putPersonBackAfterwards()
        XCTAssertTrue(row("Person").waitForExistence(timeout: 4))
        row("Person").tap()
        p(1.2)
        app.buttons["Person settings"].firstMatch.tap()
        p(0.6)
        app.buttons["Edit Person type"].firstMatch.tap()
        XCTAssertTrue(id("type-add-property").waitForExistence(timeout: 4), "the type editor opens")
        p(0.6)
        shot("type-editor")

        id("type-add-property").tap()
        p(0.8)
        app.typeText("Client")
        id("type-kind-relation").tap()
        p(0.4)
        id("type-field-target").tap()
        p(0.8)
        // #930: "Any note" first, then the vault's types by name, no plain tags.
        let order = ["type-choice-any", "type-choice-book", "type-choice-meeting", "type-choice-person", "type-choice-project"]
        let ys = order.map { name -> CGFloat in
            let e = id(name)
            XCTAssertTrue(e.waitForExistence(timeout: 3), "\(name) is listed")
            return e.frame.minY
        }
        XCTAssertEqual(ys, ys.sorted(), "Any note first, then types by name")
        XCTAssertFalse(id("type-choice-launch").exists, "a plain tag is never a target")
        for name in order { XCTAssertFalse(id(name).label.contains("#"), "\(id(name).label): names without #") }
        shot("type-editor-target")
        id("type-choice-project").tap()
        p(0.8)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        p(0.8)
        id("type-save").tap()
        p(1.2)

        let written = definition
        XCTAssertTrue(written.contains("  - name: Client\n    key: client\n    type: relation\n    target: project"), written)
        XCTAssertTrue(written.contains("kore: tag"))
        XCTAssertFalse(id("type-add-property").exists, "the sheet closed")
    }

    func testCancelWithEditsAsksBeforeDiscarding() {
        row("Person").tap()
        p(1.2)
        app.buttons["Person settings"].firstMatch.tap()
        p(0.6)
        app.buttons["Edit Person type"].firstMatch.tap()
        XCTAssertTrue(id("type-add-property").waitForExistence(timeout: 4))
        let before = definition
        id("type-add-property").tap()
        p(0.8)
        app.typeText("Budget")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        p(0.8)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Discard"].firstMatch.waitForExistence(timeout: 3), "edits are not dropped silently")
        app.buttons["Discard"].firstMatch.tap()
        p(1)
        XCTAssertEqual(definition, before, "nothing written")
    }

    /// Views: a type without saved views lists the one its page shows. One
    /// tap adds a missing layout with the property it needs, a tap on a view
    /// opens its page, a deleted one comes back, and Save writes them.
    func testViewsAreAddedNamedAndDeleted() {
        putPersonBackAfterwards()
        row("Person").tap()
        p(1.2)
        app.buttons["Person settings"].firstMatch.tap()
        p(0.6)
        app.buttons["Edit Person type"].firstMatch.tap()
        XCTAssertTrue(id("type-add-property").waitForExistence(timeout: 4), "the type editor opens")
        func reach(_ element: XCUIElement) {
            for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow); p(0.5) }
            XCTAssertTrue(element.exists && element.isHittable, "\(element) is on screen")
        }
        reach(id("type-view-another"))
        XCTAssertTrue(id("type-view-Table").exists)
        XCTAssertFalse(app.staticTexts["Ready"].exists)
        shot("type-editor-views")

        id("type-view-add-calendar").tap()
        XCTAssertTrue(id("type-view-Calendar").waitForExistence(timeout: 3))
        XCTAssertTrue(id("type-view-Calendar").label.contains("Placed by Date, a new property"), id("type-view-Calendar").label)
        reach(id("type-view-add-board"))
        id("type-view-add-board").tap()
        XCTAssertTrue(id("type-view-Board").waitForExistence(timeout: 3))
        p(0.6)
        shot("type-editor-views-added")

        reach(id("type-view-Board"))
        id("type-view-Board").tap()
        let field = id("type-view-name")
        XCTAssertTrue(field.waitForExistence(timeout: 3), "a view opens its page")
        shot("type-editor-view-page")
        field.tap()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "Pipeline\n")
        p(0.5)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(id("type-view-Pipeline").waitForExistence(timeout: 3))

        id("type-view-Calendar").tap()
        reach(id("type-view-delete"))
        id("type-view-delete").tap()
        let undo = id("type-view-undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "a deleted view can come back")
        XCTAssertFalse(id("type-view-Calendar").exists)
        p(0.6)
        shot("type-editor-views-deleted")
        undo.tap()
        XCTAssertTrue(id("type-view-Calendar").waitForExistence(timeout: 3))
        id("type-save").tap()
        p(1.2)

        let written = definition
        let views = written.components(separatedBy: "\nviews:").last?.components(separatedBy: "\n").filter { $0.hasPrefix("    name: ") }.map { String($0.dropFirst(10)) } ?? []
        XCTAssertEqual(views, ["Table", "Calendar", "Pipeline"], written)
        XCTAssertTrue(written.contains("    key: date\n    type: date"), written)
        XCTAssertTrue(written.contains("    key: status\n    type: status"), written)
        shot("type-editor-views-saved")
    }
}
