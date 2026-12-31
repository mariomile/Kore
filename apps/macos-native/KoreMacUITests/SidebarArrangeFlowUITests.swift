import XCTest

/// The sidebar in the person's own order (Tauri's sidebar-nav.tsx and
/// sidebar-sortable-section.tsx): pages and shelves move by drag and by
/// menu, hide, come back from the hidden line, and stay so after a relaunch.
final class SidebarArrangeFlowUITests: KoreFlowTestCase {
    private let pages = ["Pencil", "Note", "Checklist", "Chat", "Graph", "Layers"]
    private let shelves = ["Pinned", "Folders", "Types", "Tags", "Library"]

    /// The other flows find the sidebar as it was.
    override func tearDown() {
        launch(["-KoreFreshSidebar"]).terminate()
        super.tearDown()
    }

    func testAPageMovesToMorePagesStaysThereAndComesBackToItsPlace() {
        var app = launchFresh()
        let graph = element(app, "sidebar.nav.Graph")
        graph.rightClick()
        let hide = app.menuItems["Move to More pages"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "a page's right click takes it out of the row")
        shot(app, "sidebar-arrange-page-menu")
        hide.click()
        XCTAssertTrue(graph.waitForNonExistence(timeout: 5), "Graph leaves the top row")

        app = relaunch(app)
        XCTAssertFalse(element(app, "sidebar.nav.Graph").exists, "Graph is still out of the row after a relaunch")
        keep(app, "Graph")
        XCTAssertTrue(element(app, "sidebar.nav.Graph").waitForExistence(timeout: 5), "Graph is back")
        XCTAssertEqual(pageOrder(app), pages, "Graph came back to its place")
    }

    /// The pages used less are one click away in the •••, open or closed
    /// sidebar, and any of them can have a button.
    func testMorePagesOpensTheOthersAndGivesOneAButton() {
        var app = launchFresh()
        element(app, "sidebar.nav.more").click()
        for page in ["Bases", "Insights", "Activity", "Browser"] {
            XCTAssertTrue(inMore(app, page).waitForExistence(timeout: 5), "the ••• has \(page)")
        }
        shot(app, "sidebar-more-pages")
        inMore(app, "Activity").click()
        XCTAssertTrue(app.staticTexts["Activity"].firstMatch.waitForExistence(timeout: 15), "Activity opens")
        shot(app, "sidebar-more-activity")

        keep(app, "Insights")
        XCTAssertTrue(element(app, "sidebar.nav.Sym-chart").waitForExistence(timeout: 5), "Insights has a button")
        shot(app, "sidebar-more-kept")
        app = relaunch(app)
        XCTAssertTrue(element(app, "sidebar.nav.Sym-chart").exists, "and keeps it after a relaunch")

        app.typeKey("\\", modifierFlags: .command)
        sleep(1)
        XCTAssertTrue(element(app, "rail.more").exists, "the closed sidebar has the ••• too")
        element(app, "rail.more").click()
        XCTAssertTrue(inMore(app, "Browser").waitForExistence(timeout: 5))
        shot(app, "sidebar-more-strip")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.menuItems["Show in sidebar"].firstMatch.waitForNonExistence(timeout: 5), "Escape closes the menu")
        // The next flows find the sidebar as the app last kept it, so it has to be open before the app is closed.
        app.typeKey("\\", modifierFlags: .command)
        sleep(1)
        XCTAssertTrue(element(app, "sidebar.nav.more").isHittable, "the sidebar opens again")
    }

    func testPagesMoveByMenuAndByDragAndStayMoved() {
        var app = launchFresh()
        XCTAssertEqual(pageOrder(app), pages, "a fresh sidebar has the default order")
        element(app, "sidebar.nav.Checklist").rightClick()
        choose(app, "Move left")
        XCTAssertEqual(pageOrder(app), ["Pencil", "Checklist", "Note", "Chat", "Graph", "Layers"], "Move left passes one page")

        drag(element(app, "sidebar.nav.Graph"), onto: element(app, "sidebar.nav.Pencil"))
        let moved = ["Graph", "Pencil", "Checklist", "Note", "Chat", "Layers"]
        XCTAssertEqual(pageOrder(app), moved, "a drag puts Graph first")
        shot(app, "sidebar-arrange-pages")

        app = relaunch(app)
        XCTAssertEqual(pageOrder(app), moved, "the order is still there after a relaunch")
        element(app, "sidebar.nav.Layers").click()
        XCTAssertTrue(element(app, "canvas.new").waitForExistence(timeout: 15), "a click still opens the page")
    }

    func testShelvesMoveByMenuAndByDragHideAndStaySo() {
        var app = launchFresh()
        let start = shelfOrder(app)
        XCTAssertTrue(start.starts(with: ["Folders", "Types", "Tags"]) || start == ["Pinned", "Folders", "Types", "Tags"],
                      "the default order, with the Library hidden: \(start)")
        XCTAssertTrue(element(app, "sidebar.hidden").exists, "the hidden Library has its way back")
        options(app, "Types")
        shot(app, "sidebar-arrange-shelf-menu")
        choose(app, "Move up")
        XCTAssertLessThan(place(app, "Types"), place(app, "Folders"), "Move up passes one shelf")

        drag(element(app, "shelf.Tags"), onto: element(app, "shelf.Types"))
        XCTAssertLessThan(place(app, "Tags"), place(app, "Types"), "a drag puts Tags above Types")

        options(app, "Folders")
        choose(app, "Hide section")
        XCTAssertTrue(element(app, "shelf.Folders").waitForNonExistence(timeout: 5), "Folders is hidden")
        let arranged = shelfOrder(app)
        fold(app, ["Types", "Tags"])
        shot(app, "sidebar-arrange-shelves")

        app = relaunch(app)
        XCTAssertEqual(shelfOrder(app), arranged, "the shelves are as they were left after a relaunch")
        show(app, "Folders")
        XCTAssertTrue(element(app, "shelf.Folders").waitForExistence(timeout: 5), "Folders is back")
        XCTAssertGreaterThan(place(app, "Folders"), place(app, "Types"), "Folders came back to its place")
    }

    /// Pinned notes follow their `pinned:` number, the bare ones after; a
    /// drag writes the new places into the notes.
    func testPinnedNotesKeepTheirOrderAndMoveByDrag() throws {
        var app = launchFresh()
        fold(app, ["Pinned"])
        XCTAssertTrue(element(app, "sidebar.pinned.Recipes").waitForExistence(timeout: 10), "the pinned notes show")
        XCTAssertEqual(pinnedOrder(app), ["Pin flow beta", "Pin flow alpha", "Recipes"], "numbered pins first, by number")
        drag(element(app, "sidebar.pinned.Recipes"), onto: element(app, "sidebar.pinned.Pin flow beta"))
        let moved = ["Recipes", "Pin flow beta", "Pin flow alpha"]
        XCTAssertEqual(pinnedOrder(app), moved, "the drag puts Recipes first")
        shot(app, "sidebar-arrange-pinned")
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        XCTAssertTrue(try String(contentsOf: vault.appendingPathComponent("Inbox/Recipes.md"), encoding: .utf8).contains("pinned: 0\n"), "the note holds its place")

        app = relaunch(app)
        XCTAssertEqual(pinnedOrder(app), moved, "the order is the vault's: it is there after a relaunch")
    }

    /// The types go by name until one is dragged; the order is the vault's.
    func testTypesMoveByDragAndStayMoved() throws {
        var app = launchFresh()
        fold(app, ["Types"])
        let types = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.type.'"))
        XCTAssertTrue(types.element(boundBy: 1).waitForExistence(timeout: 15), "the vault has two types to order")
        func order() -> [String] {
            var seen = Set<String>()
            return types.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier).filter { seen.insert($0).inserted }
        }
        let start = order(), last = try XCTUnwrap(start.last)
        drag(element(app, last), onto: element(app, start[0]))
        sleep(1)
        let moved = [last] + start.dropLast()
        XCTAssertEqual(order(), moved, "the drag puts it first")
        shot(app, "sidebar-arrange-types")
        app = relaunch(app)
        XCTAssertTrue(types.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(order(), moved, "the order is the vault's: it is there after a relaunch")
        // As the other flows find it.
        drag(element(app, last), onto: element(app, start[start.count - 2]))
        sleep(1)
        XCTAssertEqual(order(), start)
    }

    /// The arrow on a folder's icon closes it and opens it, on the page you are on.
    func testAFoldersArrowClosesIt() {
        let app = launchFresh()
        fold(app, ["Folders"])
        // The row's identifier covers its arrow: the arrow is told by its name.
        let arrow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.folder.' AND label BEGINSWITH 'Expand '")).firstMatch
        XCTAssertTrue(arrow.waitForExistence(timeout: 15), "a folder with folders has its arrow")
        let name = arrow.label.dropFirst("Expand ".count)
        let folders = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.folder.'"))
        let closed = folders.count
        arrow.click()
        let back = app.buttons["Collapse \(name)"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "open, the arrow closes it")
        sleep(1)
        shot(app, "sidebar-branch")
        XCTAssertGreaterThan(folders.count, closed, "the arrow shows what is inside")
        back.click()
        sleep(1)
        XCTAssertEqual(folders.count, closed, "and back")
    }

    /// A pinned day stands among the pinned notes under its date, opens the
    /// day, and is pinned and unpinned from the day itself as a note is.
    func testAPinnedDayOpensItsDayAndUnpinsFromIt() throws {
        let app = launchFresh()
        fold(app, ["Pinned"])
        let row = element(app, "sidebar.pinned.2026-02-03")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the pinned day shows")
        XCTAssertLessThan(element(app, "sidebar.pinned.Pin flow alpha").frame.minY, row.frame.minY, "after the numbered pins")
        XCTAssertLessThan(row.frame.minY, element(app, "sidebar.pinned.Recipes").frame.minY, "before a later title")
        // From a note just open: its editor must not take the day's change.
        element(app, "sidebar.pinned.Pin flow alpha").click()
        sleep(1)
        row.click()
        XCTAssertTrue(named(app, "Feb 3").waitForExistence(timeout: 10), "the row opens the day")
        shot(app, "sidebar-pinned-day")

        app.buttons["More"].firstMatch.click()
        let unpin = named(app, "Unpin")
        XCTAssertTrue(unpin.waitForExistence(timeout: 5), "the day's menu offers Unpin")
        shot(app, "pinned-day-menu")
        unpin.click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "unpinned, it leaves the shelf")

        quickOpen(app, ">Pin")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the command pins the day in front")
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        XCTAssertTrue(try String(contentsOf: vault.appendingPathComponent("daily/2026-02-03.md"), encoding: .utf8).contains("pinned: true\n"), "the day's file says so")
        XCTAssertTrue(try String(contentsOf: vault.appendingPathComponent("Knowledge/Pin flow alpha.md"), encoding: .utf8).contains("pinned: 1\n"), "the note open before keeps its own")
    }

    func testTheArrangedSidebarInDark() {
        let app = launchFresh(["-kore.mac.theme", "dark"], shot: "sidebar-arrange-default-dark")
        fold(app, ["Pinned"])
        element(app, "sidebar.pinned.2026-02-03").click()
        sleep(1)
        shot(app, "sidebar-pinned-day-dark")
        fold(app, ["Pinned"])
        element(app, "sidebar.nav.Graph").rightClick()
        choose(app, "Move to More pages")
        element(app, "sidebar.nav.more").click()
        XCTAssertTrue(inMore(app, "Graph").waitForExistence(timeout: 5), "the ••• has it")
        shot(app, "sidebar-more-pages-dark")
        app.typeKey(.escape, modifierFlags: [])
        drag(element(app, "sidebar.nav.Chat"), onto: element(app, "sidebar.nav.Pencil"))
        options(app, "Folders")
        choose(app, "Hide section")
        fold(app, ["Types", "Tags"])
        XCTAssertEqual(pageOrder(app).first, "Chat", "the drag works in dark too")
        shot(app, "sidebar-arrange-dark")
    }

    // MARK: Steps

    /// A fresh sidebar with its shelves folded to one line each, so all of
    /// it is on screen and a drag covers a known distance.
    private func launchFresh(_ extra: [String] = [], shot name: String = "sidebar-arrange-default") -> XCUIApplication {
        // The bare flag goes last: before a pair, it takes the pair's key as its
        // value, and the "NO" left over is a file to open, so no window opens.
        let app = ready(launch(["-kore.mac.sidebarTabs", "NO"] + extra + ["-KoreFreshSidebar"]))
        shot(app, name)
        fold(app, ["Pinned", "Folders", "Types", "Tags"])
        return app
    }

    /// Clicks each shelf's title: folds it, or opens a folded one.
    private func fold(_ app: XCUIApplication, _ shelves: [String]) {
        for shelf in shelves where element(app, "shelf.\(shelf)").exists { element(app, "shelf.\(shelf)").click(); sleep(1) }
    }

    /// The app again, without the reset: what was arranged must be on disk.
    private func relaunch(_ app: XCUIApplication) -> XCUIApplication {
        app.terminate()
        return ready(launch(["-kore.mac.sidebarTabs", "NO"]))
    }

    private func ready(_ app: XCUIApplication) -> XCUIApplication {
        XCTAssertTrue(element(app, "sidebar.nav.Pencil").waitForExistence(timeout: 30), "the top row shows")
        XCTAssertTrue(element(app, "shelf.Tags").waitForExistence(timeout: 30), "the shelves show")
        return app
    }

    private func choose(_ app: XCUIApplication, _ title: String) {
        let item = app.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the menu has \(title)")
        item.click()
        sleep(1)
    }

    /// Opens a shelf's ••• , which shows on hover.
    private func options(_ app: XCUIApplication, _ shelf: String) {
        rest(on: element(app, "shelf.\(shelf)"))
        element(app, "shelf.options.\(shelf)").click()
    }

    private func show(_ app: XCUIApplication, _ title: String) {
        let hidden = element(app, "sidebar.hidden")
        XCTAssertTrue(hidden.waitForExistence(timeout: 5), "the sidebar says something is hidden")
        hidden.click()
        choose(app, "Show \(title)")
    }

    /// A page in the open •••, not its twin in the Go menu.
    private func inMore(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.menus.containing(.menuItem, identifier: "Show in sidebar").menuItems[title].firstMatch
    }

    /// Gives a page in the ••• a button.
    private func keep(_ app: XCUIApplication, _ title: String) {
        element(app, "sidebar.nav.more").click()
        let list = app.menuItems["Show in sidebar"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the ••• offers a button")
        list.click()
        let item = list.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "for \(title)")
        item.click()
        sleep(1)
    }

    private func drag(_ item: XCUIElement, onto target: XCUIElement) {
        let middle = CGVector(dx: 0.5, dy: 0.5)
        drag(from: item.coordinate(withNormalizedOffset: middle), to: target.coordinate(withNormalizedOffset: middle))
        sleep(1)
    }

    private func pageOrder(_ app: XCUIApplication) -> [String] {
        let order = onScreen(app, pages, "sidebar.nav.") { $0.minX }
        print("[e2e] sidebar pages: \(order)")
        return order
    }

    private func shelfOrder(_ app: XCUIApplication) -> [String] {
        let order = onScreen(app, shelves, "shelf.") { $0.minY }
        print("[e2e] sidebar shelves: \(order)")
        return order
    }

    private func pinnedOrder(_ app: XCUIApplication) -> [String] {
        let order = onScreen(app, ["Recipes", "Pin flow alpha", "Pin flow beta"], "sidebar.pinned.") { $0.minY }
        print("[e2e] pinned notes: \(order)")
        return order
    }

    private func place(_ app: XCUIApplication, _ shelf: String) -> CGFloat { element(app, "shelf.\(shelf)").frame.minY }

    private func onScreen(_ app: XCUIApplication, _ names: [String], _ prefix: String, by edge: (CGRect) -> CGFloat) -> [String] {
        names.map { ($0, element(app, prefix + $0)) }.filter(\.1.exists)
            .sorted { edge($0.1.frame) < edge($1.1.frame) }.map(\.0)
    }
}
