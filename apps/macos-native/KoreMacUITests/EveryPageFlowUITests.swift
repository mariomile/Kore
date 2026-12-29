import XCTest

/// Every page and every Settings page in the smallest window and in a usual
/// one: no control past the window's side, no two in one place, no short words
/// cut. Pages were fixed one at a time for years of these; this holds them all.
final class EveryPageFlowUITests: KoreFlowTestCase {
    /// Both fit the free part of the smallest screen CI has, 1280 by 695.
    private static let sizes = [("small", CGSize(width: 760, height: 520)), ("usual", CGSize(width: 1240, height: 680))]
    private static let pages = ["Pencil", "Note", "Checklist", "Chat", "Graph", "Layers"]
    private static let settings = ["sync", "ai", "agents", "integrations", "appearance", "writing", "vault", "about"]

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    @MainActor func testEveryPageFitsItsWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size)
            for page in Self.pages {
                let button = element(app, "sidebar.nav.\(page)")
                guard button.waitForExistence(timeout: 10) else { XCTFail("the sidebar has \(page)"); continue }
                button.click()
                look(app, "\(page), \(name)")
            }
            for note in ["Audit post", "Page key flow"] {
                quickOpen(app, note)
                look(app, "\(note), \(name)")
            }
            app.terminate()
        }
    }

    /// Each of a type's views, then the sheet that edits it.
    @MainActor func testEveryViewOfATypeFitsItsWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size)
            openProjects(app)
            for view in ["all", "grid", "board", "calendar", "timeline"] {
                let tab = element(app, "type.view.\(view)")
                guard tab.waitForExistence(timeout: 20) else { XCTFail("the type has \(view)"); continue }
                tab.click()
                look(app, "Type \(view), \(name)", board: true)
            }
            element(app, "type.view.all").click()
            pick(app, "Edit the type", from: named(app, "More"))
            XCTAssertTrue(element(app, "kore.dialog").waitForExistence(timeout: 10), "the type editor opens")
            look(app, "Edit type, \(name)")
            app.terminate()
        }
    }

    /// The month over the day, and a note with its earlier versions: beside it
    /// in a wide page, under the date in a small one and in a split's pane.
    @MainActor func testTheMonthAndTheVersionsFitTheirWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size, ["-KoreDemoVersions", "YES"])
            element(app, "sidebar.nav.Pencil").click()
            let month = named(app, "Month view · pinch in")
            guard month.waitForExistence(timeout: 10) else { XCTFail("the day has its month button"); continue }
            month.click()
            look(app, "Month, \(name)")
            app.typeKey(.escape, modifierFlags: [])
            quickOpen(app, name == "small" ? "Audit post" : "Page key flow")
            menu(app, "Version History")
            if name == "small" {
                walkTheVersions(app, "Versions, small")
            } else {
                XCTAssertTrue(named(app, "Versions").waitForExistence(timeout: 15), "the versions are beside the note")
                look(app, "Versions, \(name)")
                app.typeKey(.escape, modifierFlags: [])
                menu(app, "Split Right")
                sleep(1)
                // Another note: the versions lie over every pane that shows theirs.
                quickOpen(app, "Audit post")
                menu(app, "Version History")
                walkTheVersions(app, "Versions, split")
            }
            app.terminate()
        }
    }

    // TRIAL ONLY, never merged: where the list stands among the elements after
    // each arrow, for each way of opening it.
    @MainActor func testTrial0() { walkTheTree(0) }
    @MainActor func testTrial1() { walkTheTree(1) }
    @MainActor func testTrial2() { walkTheTree(2) }
    @MainActor func testTrial3() { walkTheTree(3) }
    @MainActor func testTrial4() { walkTheTree(4) }
    @MainActor func testTrial5() { walkTheTree(5) }
    @MainActor func testTrial6() { walkTheTree(6) }

    @MainActor private func walkTheTree(_ kind: Int) {
        let app = launch(Self.sizes[0].1, ["-KoreDemoVersions", "YES", "-KoreVersionsTrial", "\(kind)"])
        quickOpen(app, "Audit post")
        menu(app, "Version History")
        let pill = element(app, "versions.pill")
        guard pill.waitForExistence(timeout: 15) else { return XCTFail("no pill") }
        pill.click()
        sleep(1)
        whereIsTheList(app, kind, "opened")
        for step in 1...5 {
            app.typeKey(.downArrow, modifierFlags: [])
            usleep(500_000)
            whereIsTheList(app, kind, "down \(step)")
        }
        sleep(3)
        whereIsTheList(app, kind, "3 s later")
        shot(app, "trial-\(kind)")
        app.typeKey(.upArrow, modifierFlags: [])
        usleep(500_000)
        whereIsTheList(app, kind, "up")
        app.terminate()
    }

    /// The way from the app to every popover, to the list, and to its last line.
    @MainActor private func whereIsTheList(_ app: XCUIApplication, _ kind: Int, _ moment: String) {
        guard let tree = try? app.snapshot() else { return print("[e2e] trial \(kind) \(moment): no snapshot") }
        var found: [String] = [], count = 0, pill = ""
        func check(_ item: XCUIElementSnapshot, _ path: [String]) {
            count += 1
            let here = path + ["\(item.elementType.rawValue)#\(item.identifier)"]
            if item.identifier == "versions.pill" { pill = item.label }
            let words = item.label + ((item.value as? String) ?? "")
            if item.elementType == .popover || item.identifier == "versions.popover" || words.hasPrefix("Kore Cloud keeps") {
                found.append(here.joined(separator: ">"))
            }
            for child in item.children { check(child, here) }
        }
        check(tree, [])
        print("[e2e] trial \(kind) \(moment): \(count) elements, asked by name \(element(app, "versions.popover").exists), pill '\(pill)', at \(found.isEmpty ? "NOWHERE" : found.joined(separator: " | "))")
    }

    /// Two panes in the smallest window that takes two are as narrow as one gets.
    @MainActor func testTheVersionsFitTheNarrowestPane() {
        let app = launch(CGSize(width: 772, height: 520), ["-KoreDemoVersions", "YES", "-kore.mac.sidebarWidth", "260"])
        quickOpen(app, "Page key flow")
        menu(app, "Split Right")
        XCTAssertTrue(named(app, "Open in this pane").waitForExistence(timeout: 10), "the window splits")
        quickOpen(app, "Marks flow")
        menu(app, "Version History")
        XCTAssertTrue(element(app, "versions.pill").waitForExistence(timeout: 15), "the narrowest pane has its versions")
        look(app, "Versions, narrowest")
        shot(app, "Versionsnarrowest")
        app.terminate()
    }

    /// A narrow page's versions, from the newest to the one with the longest
    /// date, with the arrows. Esc closes the list, then the versions.
    @MainActor private func walkTheVersions(_ app: XCUIApplication, _ page: String) {
        let pill = element(app, "versions.pill"), list = element(app, "versions.popover")
        guard pill.waitForExistence(timeout: 15) else { return XCTFail("\(page): the date opens the versions") }
        look(app, page)
        pill.click()
        guard list.waitForExistence(timeout: 10) else { return XCTFail("\(page): the list opens") }
        sleep(1)
        expectWholeLayout(of: list, page: "\(page), list")
        shot(app, page.filter(\.isLetter) + "-list")
        for _ in 0..<8 { app.typeKey(.downArrow, modifierFlags: []) }
        // The steps rebuild its rows: ask until they stand. On a slow Mac the
        // list was on screen and still not among the elements after 2 seconds.
        XCTAssertTrue(list.waitForExistence(timeout: 10), "\(page): the arrows leave the list open")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "\(page): Esc closes the list")
        XCTAssertTrue(pill.exists, "\(page): and leaves the version on the page")
        let oldest = pill.label
        XCTAssertNotNil(oldest.range(of: #", \d{4}, \d"#, options: .regularExpression), "\(page): the arrows went to the oldest, with its year: \(oldest)")
        look(app, "\(page), oldest")
        shot(app, page.filter(\.isLetter) + "-oldest")
        pill.click()
        let row = list.buttons.matching(NSPredicate(format: "label ENDSWITH 'Created'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10) && row.isHittable, "\(page): the list opens on the version shown")
        list.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 600)
        list.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now, '")).firstMatch.click()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "\(page): a click picks a version and closes the list")
        XCTAssertTrue(pill.label.hasSuffix("The note as it is now"), "\(page): it is the one picked: \(pill.label)")
        XCTAssertFalse(named(app, "Restore").exists, "\(page): nothing to restore on Now")
        look(app, "\(page), now")
        pill.click()
        XCTAssertTrue(list.waitForExistence(timeout: 10), "\(page): the date opens the list again")
        pill.click()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "\(page): and closes it")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "\(page): Esc goes back to the note")
    }

    /// The pages that stop at a width of their own, and that width: each stands
    /// in the middle of the pane, its title at the column's edge.
    @MainActor func testAPageWithAColumnStandsInTheMiddle() {
        let app = launch(Self.sizes[1].1, ["-kore.mac.sidebarWidth", "260"])
        for (page, width) in [("Activity", 720), ("Insights", 720), ("Bases", 704), ("Tasks", 816)] as [(String, CGFloat)] {
            menu(app, page)
            sleep(2)
            shot(app, "column-\(page)")
            guard let tree = try? app.windows.firstMatch.snapshot() else { XCTFail("\(page): the page could not be read"); continue }
            let parts = all(LayoutNode(tree))
            // The page's own scroller is wider than the sidebar's; the tabs' is
            // a low strip, and a tab's title stands in the title bar.
            let bar: CGFloat = 44
            guard let pane = parts.filter({ $0.kind == .scroller && $0.frame.height > bar * 2 }).map(\.frame).max(by: { $0.width < $1.width }),
                  let title = parts.first(where: { $0.kind == .words && $0.name == page && $0.frame.minX >= pane.minX && $0.frame.minY >= tree.frame.minY + bar })?.frame
            else { XCTFail("\(page): no title"); continue }
            XCTAssertGreaterThan(pane.width, width + 100, "\(page): the pane is wide enough to tell")
            // A scroll bar that always shows moves a column by half its own width.
            XCTAssertEqual(title.minX - pane.minX, (pane.width - width) / 2, accuracy: 9, "\(page) stands in the middle")
        }
    }

    @MainActor func testEverySettingsPageFitsASmallWindow() {
        for page in Self.settings {
            let app = launch(Self.sizes[0].1, ["-kore.mac.settingsPage", page])
            menu(app, "Settings…")
            look(app, "Settings \(page), small")
            shot(app, "settings-\(page)-small")
            expectTitleOverItsColumn(app, page)
            app.terminate()
        }
    }

    /// The title of a Settings page starts where its column does: something
    /// under it begins there, a word or a card, and no word begins before.
    @MainActor private func expectTitleOverItsColumn(_ app: XCUIApplication, _ page: String) {
        let title = element(app, "settings.title").frame
        guard let card = try? element(app, "settings.card").snapshot() else { return XCTFail("\(page): Settings could not be read") }
        let under = all(LayoutNode(card)).filter { $0.kind != .other && $0.frame.minY >= title.maxY && $0.frame.minX > title.minX - 60 }
        XCTAssertTrue(under.contains { abs($0.frame.minX - title.minX) <= 1 }, "\(page): nothing starts under the title, at \(title.minX)")
        let before = under.filter { $0.kind == .words && $0.frame.minX < title.minX - 1 }.map(\.name)
        XCTAssertEqual(before, [], "\(page): words start before the title")
    }

    private func all(_ node: LayoutNode) -> [LayoutNode] { [node] + node.children.flatMap(all) }

    @MainActor private func look(_ app: XCUIApplication, _ page: String, board: Bool = false) {
        sleep(2)
        expectWholeLayout(of: app.windows.firstMatch, page: page, board: board)
    }

    /// The app in a window of `size`.
    private func launch(_ size: CGSize, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(["-KoreWindowSize", "\(Int(size.width))x\(Int(size.height))"] + extra)
        let window = app.windows.firstMatch
        for _ in 0..<20 {
            let now = window.frame.size
            if abs(now.width - size.width) <= 8, abs(now.height - size.height) <= 8 { return app }
            usleep(500_000)
        }
        XCTFail("the window is \(window.frame.size), \(size) was asked")
        return app
    }
}
