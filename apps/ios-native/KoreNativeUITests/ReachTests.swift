import XCTest

/// Release gate: every Settings page and the pages they push scroll to their
/// last row, and that row sits clear of the floating tab bar and takes a tap.
/// Run in light and dark (`TEST_RUNNER_KORE_SCHEME`); shots of each page's
/// bottom go to `$KORE_SHOTS/gate-<page>-<scheme>.png`. See bench/release-gate.md.
final class ReachTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
        p(1.0)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/gate-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private var onScreen: CGRect { app.windows.firstMatch.frame }

    /// The top of the floating tab bar: its Daily button's frame, less a margin.
    private var tabBarTop: CGFloat {
        let daily = app.buttons.matching(identifier: "Daily").allElementsBoundByIndex.first { $0.exists && onScreen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        return (daily?.frame.minY ?? onScreen.maxY) - 4
    }

    /// The page's scrolling container: a List, or a plain scroll view.
    private var page: XCUIElement {
        // The one in front: screens behind (Daily under Settings, a list
        // under a sheet) keep their containers in the tree but take no tap.
        // Never a sideways strip inside the page (the AI page's choices): a
        // swipe up from one that sits low starts on the tab bar.
        let front = (app.collectionViews.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex)
            .filter { $0.exists && onScreen.intersects($0.frame) && $0.frame.height > onScreen.height / 4 && $0.isHittable }
        return front.last ?? app.scrollViews.firstMatch
    }

    /// The page's lowest row (a List cell, or a button in a scroll view) on screen.
    private func lastCell() -> XCUIElement? {
        guard page.exists else { return nil }
        let page = self.page
        let rows = page.elementType == .collectionView ? page.cells : page.buttons
        return rows.allElementsBoundByIndex
            .filter { $0.exists && !$0.frame.isEmpty && $0.frame.minY >= onScreen.minY && $0.frame.maxY <= onScreen.maxY + 1 && $0.frame.height < onScreen.height / 2 }
            .max { $0.frame.maxY < $1.frame.maxY }
    }

    /// Scrolls the page until its bottom stops moving, then checks the last row.
    private func reachBottom(_ tag: String, tabBar: Bool = true) {
        var previous: CGFloat = -1
        for _ in 0..<12 {
            page.swipeUp(velocity: .fast)
            p(0.5)
            let bottom = lastCell()?.frame.maxY ?? -1
            if abs(bottom - previous) < 1 { break }
            previous = bottom
        }
        p(0.6)
        guard let last = lastCell() else { return shot(tag) }
        if tabBar { XCTAssertLessThanOrEqual(last.frame.maxY, tabBarTop, "\(tag): the last row ends under the tab bar") }
        // A row with a control in it must take a tap; a row of text only has to be in view.
        let control = last.elementType == .button ? last : last.buttons.firstMatch
        print("[reach] \(tag) last \(last.frame) type \(last.elementType.rawValue) control \(control.exists)")
        for (index, list) in (app.collectionViews.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex).enumerated() where list.exists {
            print("[reach] \(tag) container \(index) type \(list.elementType.rawValue) \(list.frame) takesTap \(list.isHittable) cells \(list.cells.count) buttons \(list.buttons.count) first '\(list.buttons.firstMatch.exists ? list.buttons.firstMatch.label : "-")'")
        }
        print("[reach] \(tag) ROW\n\(last.debugDescription)\n[reach] \(tag) CONTROL\n\(control.exists ? control.debugDescription : "none")\n[reach] \(tag) END")
        if control.exists { XCTAssertTrue(control.isHittable, "\(tag): the last row takes no tap: \(control.debugDescription.prefix(300)) in \(page.elementType.rawValue)") }
        shot(tag)
    }

    private func openSettings() {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        p(0.8)
    }

    private func open(_ label: String) {
        let row = app.buttons[label].firstMatch.exists ? app.buttons[label].firstMatch : app.staticTexts[label].firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "row \(label)")
        row.tap()
        p(1.0)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        p(0.7)
    }

    private func toTop() {
        page.swipeDown(velocity: .fast)
        page.swipeDown(velocity: .fast)
        p(0.4)
    }

    func testEverySettingsPageReachesItsLastRow() {
        openSettings()
        reachBottom("home")
        for page in ["Sync", "AI in Kore", "Connect Agents", "Connected apps", "Appearance", "Writing", "About Kore"] {
            toTop()
            open(page)
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 4), "\(page) opens")
            reachBottom(page.lowercased().replacingOccurrences(of: " ", with: "-"))
            if page == "Connect Agents" {
                open("Memory")
                // The gate vault has no memory contract: an empty state, nothing to scroll.
                XCTAssertTrue(app.staticTexts["Memory isn\u{2019}t set up in this vault"].waitForExistence(timeout: 5), "memory: no empty state")
                shot("memory")
                back()
                toTop()
                // The gate has no Kore Cloud, so the apps wait for it and the one
                // button leads to Sync. AgentApprovalFlowTests opens each app's steps.
                open("agents-set-up-cloud")
                XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 4), "Set up leads to Sync")
                back()
            }
            if page == "Sync" {
                toTop()
                app.buttons["sync-with-koreCloud"].firstMatch.tap()
                p(1.0)
                XCTAssertTrue(app.navigationBars["Connect to Kore Cloud"].waitForExistence(timeout: 4), "the Kore Cloud row opens its steps")
                XCTAssertTrue(app.buttons["pairing-paste"].isHittable, "Paste takes a tap")
                shot("join")
                app.buttons["Close"].firstMatch.tap()
                p(0.6)
            }
            back()
        }
        toTop()
        app.buttons["vault-card"].firstMatch.tap()
        p(1.0)
        reachBottom("vault")
    }
}
