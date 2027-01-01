import XCTest

/// Every page and every Settings page in the smallest window and in a usual
/// one: no control past the window's side, no two in one place, no short words
/// cut. Pages were fixed one at a time for years of these; this holds them all.
final class EveryPageFlowUITests: KoreFlowTestCase {
    /// Both fit the free part of the smallest screen CI has: 695 high, and
    /// 1024 wide on GitHub's Macs, where the usual one is as wide as that.
    private static let sizes = [("small", CGSize(width: 760, height: 520)), ("usual", CGSize(width: min(1240, KoreFlowTestCase.knownSize.width), height: 680))]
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
                look(app, "Type \(view), \(name)", reach: view == "timeline" ? .both : .right)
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
        // On screen is not enough: once the bar made its date anew, the list
        // stayed there and was gone for VoiceOver.
        XCTAssertTrue(list.waitForExistence(timeout: 5), "\(page): the arrows leave the list open")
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
        XCTAssertFalse(named(app, "Restore this version").exists, "\(page): nothing to restore on Now")
        look(app, "\(page), now")
        pill.click()
        XCTAssertTrue(list.waitForExistence(timeout: 10), "\(page): the date opens the list again")
        pill.click()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "\(page): and closes it")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "\(page): Esc goes back to the note")
    }

    /// The pages that stop at a width of their own, and that width: each stands
    /// in the middle of the pane, its title at the column's edge. Activity's
    /// column holds two panes and takes all of a window this wide.
    /// Wider than GitHub's screen: only a wide pane tells the middle from its
    /// edge, and the pages are read, never clicked.
    @MainActor func testAPageWithAColumnStandsInTheMiddle() {
        let app = launch(CGSize(width: 1240, height: 680), ["-kore.mac.sidebarWidth", "260"])
        for (page, width) in [("Insights", 720), ("Bases", 704), ("Tasks", 816)] as [(String, CGFloat)] {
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

    /// What Connect Agents folds under Advanced, with remote access on: its
    /// rows of buttons once made the page wider than a small window.
    @MainActor func testTheAdvancedWaysInFitASmallWindow() {
        let app = launch(Self.sizes[0].1, ["-kore.mac.settingsPage", "agents", "-kore.mac.remoteAccessEnabled.test-build", "YES"])
        menu(app, "Settings…")
        let advanced = named(app, "Advanced")
        XCTAssertTrue(advanced.waitForExistence(timeout: 10), "the page has its Advanced")
        reveal(app, advanced)
        advanced.click()
        for (part, last) in [("skills", "Copy config"), ("remote", "Add agent"), ("repository", "Set up GitHub sync")] {
            let button = named(app, last)
            XCTAssertTrue(button.waitForExistence(timeout: 10), "Advanced has \(last)")
            reveal(app, button)
            look(app, "Advanced \(part), small")
            shot(app, "settings-agents-advanced-\(part)-small")
        }
    }

    /// Each Settings page opens at its top, however far down the last one was.
    @MainActor func testTheNextSettingsPageOpensAtItsTop() {
        // A page named at launch holds until the app quits, so this one is picked.
        let app = launch(Self.sizes[0].1)
        openSettings(app, page: "Connect Agents")
        let advanced = named(app, "Advanced"), title = element(app, "settings.title")
        XCTAssertTrue(advanced.waitForExistence(timeout: 10), "the page has its Advanced")
        reveal(app, advanced)
        app.buttons["Appearance"].firstMatch.click()
        let theme = named(app, "Theme")
        XCTAssertTrue(theme.waitForExistence(timeout: 10), "Appearance opens")
        sleep(1)
        XCTAssertGreaterThanOrEqual(theme.frame.minY, title.frame.maxY, "its first words stand under the title")
    }

    /// A personality's row has the most controls of any: they once pushed
    /// AI in Kore past the side of a small window. So does the form of a new one.
    @MainActor func testAPersonalityFitsASmallWindow() {
        let app = launch(Self.sizes[0].1, ["-kore.mac.settingsPage", "ai"], vault: "KORE_UITEST_PERSONALITY_VAULT")
        menu(app, "Settings…")
        let model = element(app, "personality.model.quillflow")
        XCTAssertTrue(model.waitForExistence(timeout: 10), "the row has its model")
        reveal(app, model)
        look(app, "Personality, small")
        shot(app, "settings-personality-small")
        let add = named(app, "New personality")
        reveal(app, add)
        add.click()
        let form = element(app, "personality.model")
        XCTAssertTrue(form.waitForExistence(timeout: 10), "the form of a new one opens")
        reveal(app, form)
        look(app, "New personality, small")
        shot(app, "settings-personality-new-small")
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

    @MainActor private func look(_ app: XCUIApplication, _ page: String, reach: LayoutReach = .none) {
        sleep(2)
        expectWholeLayout(of: app.windows.firstMatch, page: page, reach: reach)
    }

    /// The app in a window of `size`.
    private func launch(_ size: CGSize, _ extra: [String] = [], vault: String = "KORE_UITEST_VAULT") -> XCUIApplication {
        let app = launch(["-KoreWindowSize", "\(Int(size.width))x\(Int(size.height))"] + extra, vault: vault)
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
