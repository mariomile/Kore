import XCTest
@testable import Kore_Native

/// The rules the window's tabs follow: where one opens, which comes to the
/// front, how a closed one comes back, and tabs that become panes.
@MainActor
final class OpenTabsTests: XCTestCase {
    private var tabs: OpenTabs!

    /// Daily notes, All notes, Tasks, Graph: Graph in front.
    override func setUp() async throws {
        tabs = OpenTabs()
        for route in [MacRoute.allNotes, .tasks, .graph] { tabs.open(route) }
        XCTAssertEqual(routes, [.today, .allNotes, .tasks, .graph])
        XCTAssertEqual(tabs.active, 3)
    }

    private var routes: [MacRoute] { tabs.all.map(\.route) }
    private var front: MacRoute { tabs.front.route }
    private func id(_ route: MacRoute) -> MacTab.ID { tabs.all.first { $0.route == route }!.id }

    // MARK: Opening and choosing

    func testATabOpensAfterTheOneInFront() {
        tabs.select(id(.today))
        tabs.open(.canvases)
        XCTAssertEqual(routes, [.today, .canvases, .allNotes, .tasks, .graph])
        XCTAssertEqual(front, .canvases)
    }

    func testATabOpenedFromAPinnedOneGoesAfterThePinned() {
        tabs.togglePin(id(.today))
        tabs.togglePin(id(.allNotes))
        tabs.select(id(.today))
        tabs.open(.canvases)
        XCTAssertEqual(routes, [.today, .allNotes, .canvases, .tasks, .graph])
        XCTAssertEqual(front, .canvases)
    }

    func testSteppingWrapsRound() {
        tabs.step(1)
        XCTAssertEqual(front, .today)
        tabs.step(-1)
        XCTAssertEqual(front, .graph)
        tabs.step(-1)
        XCTAssertEqual(front, .tasks)
    }

    func testNumbersChooseThePlaceAndNineTheLast() {
        tabs.select(number: 2)
        XCTAssertEqual(front, .allNotes)
        tabs.select(number: 8)
        XCTAssertEqual(front, .allNotes, "no eighth tab")
        tabs.select(number: 9)
        XCTAssertEqual(front, .graph)
    }

    func testTheKeyATabShows() {
        for _ in 0..<6 { tabs.open(.canvases) }
        XCTAssertEqual(tabs.all.count, 10)
        XCTAssertEqual([0, 7, 8, 9].map(tabs.number(at:)), [1, 8, nil, 9])
    }

    // MARK: Closing and coming back

    func testTheTabAfterTheClosedOneComesToTheFront() {
        tabs.select(id(.allNotes))
        tabs.close(id(.allNotes))
        XCTAssertEqual(front, .tasks)
        tabs.close(id(.today))
        XCTAssertEqual(front, .tasks, "one before the front leaves it in front")
        tabs.close(id(.graph))
        XCTAssertEqual(front, .tasks, "one after it too")
        tabs.close(id(.tasks))
        XCTAssertEqual(routes, [.today], "the last one goes back to Today")
    }

    func testTheLastTabInFrontGivesWayToTheOneBefore() {
        tabs.close(id(.graph))
        XCTAssertEqual(front, .tasks)
    }

    func testAClosedTabComesBackToItsPlaceWithItsPages() {
        tabs.select(id(.allNotes))
        tabs.visit(.insights)
        tabs.close(id(.insights))
        XCTAssertEqual(tabs.justClosed?.tab.route, .insights)
        tabs.reopen()
        XCTAssertEqual(routes, [.today, .insights, .tasks, .graph])
        XCTAssertEqual(front, .insights)
        XCTAssertEqual(tabs.front.back, [.allNotes])
        XCTAssertNil(tabs.justClosed)
        XCTAssertTrue(tabs.closed.isEmpty)
    }

    func testAReopenedTabTakesThePlaceOfALoneUntouchedToday() {
        tabs.close(tabs.all.filter { $0.route != .today })
        tabs.close(id(.today))
        XCTAssertEqual(tabs.closed.count, 3, "closing it changes nothing: nothing to reopen")
        tabs.reopen()
        XCTAssertEqual(routes, [.allNotes])
        tabs.reopen()
        XCTAssertEqual(routes, [.allNotes, .tasks])
    }

    func testTenClosedTabsAreKept() {
        for number in 0..<12 {
            tabs.open(.folder("Folder \(number)"))
            tabs.close(tabs.front.id)
        }
        XCTAssertEqual(tabs.closed.map(\.tab.route), (2..<12).map { .folder("Folder \($0)") })
    }

    func testThePillOfAnOlderCloseLeavesTheNewerOne() {
        let older = id(.tasks)
        tabs.close(older)
        tabs.close(id(.allNotes))
        tabs.forgetJustClosed(older)
        XCTAssertEqual(tabs.justClosed?.tab.route, .allNotes)
    }

    func testCloseTakesThePaneOfASplitFirst() {
        tabs.front.split(tabs.front.focus, side: .right, route: .chat)
        tabs.closeFront()
        XCTAssertEqual(front, .graph)
        XCTAssertEqual(tabs.all.count, 4)
        XCTAssertTrue(tabs.closed.isEmpty, "a pane is no tab to reopen")
        tabs.closeFront()
        XCTAssertEqual(front, .tasks)
        XCTAssertEqual(tabs.all.count, 3)
    }

    // MARK: Order

    func testADraggedTabTakesThePlaceOfTheOneItIsOver() {
        tabs.move(id(.today), to: id(.tasks))
        XCTAssertEqual(routes, [.allNotes, .tasks, .today, .graph])
        tabs.move(id(.today), to: id(.allNotes))
        XCTAssertEqual(routes, [.today, .allNotes, .tasks, .graph])
        XCTAssertEqual(front, .graph, "the tab in front stays in front")
    }

    // MARK: Tabs and splits

    func testATabJoinsTheSplitWithItsHistory() {
        tabs.select(id(.allNotes))
        tabs.visit(.insights)
        let dragged = tabs.front.id
        tabs.select(id(.graph))
        tabs.join(dragged, at: tabs.front.focus, side: .left)
        XCTAssertEqual(routes, [.today, .tasks, .insights])
        XCTAssertEqual(tabs.active, 2)
        XCTAssertEqual(tabs.front.tree.leaves.compactMap { tabs.front.pane($0)?.route }, [.insights, .graph])
        XCTAssertEqual(tabs.front.back, [.allNotes])
    }

    func testAPageAlreadyInTheSplitTakesTheFocusInstead() {
        let graph = tabs.front.focus
        tabs.front.split(graph, side: .right, route: .tasks)
        tabs.front.focus(graph)
        tabs.join(id(.tasks), at: graph, side: .left)
        XCTAssertEqual(tabs.all.count, 4)
        XCTAssertEqual(tabs.front.panes.count, 2)
        XCTAssertEqual(front, .tasks)
    }

    func testASplitNeverGoesInsideAPane() {
        tabs.front.split(tabs.front.focus, side: .right, route: .chat)
        let split = tabs.front.id
        tabs.select(id(.today))
        tabs.join(split, at: tabs.front.focus, side: .left)
        XCTAssertEqual(tabs.all.count, 4)
        XCTAssertFalse(tabs.front.isSplit)
    }

    func testAPaneLeavesForATabRightAfterItsSplit() {
        tabs.select(id(.allNotes))
        let left = tabs.front.focus
        tabs.front.split(left, side: .right, route: .chat)
        tabs.moveToTab(left)
        XCTAssertEqual(routes, [.today, .chat, .allNotes, .tasks, .graph])
        XCTAssertEqual(front, .allNotes)
        tabs.moveToTab(tabs.front.focus)
        XCTAssertEqual(tabs.all.count, 5, "a lone pane is its tab")
    }

    // MARK: Back and forward

    func testBackAndForwardOfTheFocusedPane() {
        XCTAssertFalse(tabs.canGoBack)
        tabs.visit(.graph)
        XCTAssertFalse(tabs.canGoBack, "the page it is on is no step")
        tabs.visit(.memory)
        tabs.visit(.insights)
        tabs.goBack(2)
        XCTAssertEqual(front, .graph)
        tabs.goBack()
        XCTAssertEqual(front, .graph)
        XCTAssertTrue(tabs.canGoForward)
        tabs.goForward()
        XCTAssertEqual(front, .memory)
    }

    func testAViewStaysOnAPageUntilThePageIsOpenedAgain() {
        let page = MacRoute.type("project")
        tabs.visit(page)
        tabs.showView("Board", on: page, in: nil)
        tabs.visit(.tasks)
        tabs.goBack()
        XCTAssertEqual(tabs.shownView(on: page, in: tabs.front.focus), "Board")
        tabs.visit(.tasks)
        tabs.visit(page)
        XCTAssertNil(tabs.shownView(on: page, in: nil))
    }

    // MARK: Kept across launches

    func testACleanRunLeavesTheKeptTabsAlone() {
        let vault = "/nowhere/\(UUID().uuidString)"
        tabs = OpenTabs(isKept: false)
        tabs.load(for: vault)
        tabs.open(.tasks)
        tabs.flush()
        XCTAssertNil(UserDefaults.standard.data(forKey: OpenTabs.key(vault)))
    }

    func testTheTabsOfAVaultComeBackAtTheNextLaunch() {
        let vault = "/nowhere/\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: OpenTabs.key(vault)) }
        tabs = OpenTabs(isKept: true)
        tabs.load(for: vault)
        XCTAssertEqual(routes, [.today], "a first open starts on Today")
        tabs.open(.tasks)
        tabs.front.split(tabs.front.focus, side: .right, route: .note("Projects/Atlas.md"))
        tabs.togglePin(tabs.front.id)
        tabs.flush()

        let next = OpenTabs(isKept: true)
        next.load(for: vault)
        XCTAssertEqual(next.all.map(\.route), routes)
        XCTAssertEqual(next.all.map(\.panes), tabs.all.map(\.panes))
        XCTAssertEqual(next.all.map(\.isPinned), [true, false])
        XCTAssertEqual(next.active, 0)
    }

    func testAnotherVaultStartsWithItsOwnTabs() {
        let vault = "/nowhere/\(UUID().uuidString)"
        tabs = OpenTabs(isKept: true)
        tabs.open(.tasks)
        tabs.close(id(.tasks))
        XCTAssertEqual(tabs.closed.count, 1)
        tabs.load(for: vault)
        XCTAssertEqual(routes, [.today])
        XCTAssertTrue(tabs.closed.isEmpty)
        XCTAssertNil(tabs.justClosed)
        XCTAssertNil(UserDefaults.standard.data(forKey: OpenTabs.key(vault)), "opening it writes nothing")
    }

    /// What the versions before this type saved, and a tab whose tree lost a pane.
    func testSavedTabsStillOpen() {
        let vault = "/nowhere/\(UUID().uuidString)", key = OpenTabs.key(vault)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let pane = "6F1D2A34-0000-4000-8000-000000000001", lost = "6F1D2A34-0000-4000-8000-000000000002"
        func tab(tree: String) -> String {
            #"{"panes":[{"id":"\#(pane)","route":{"tasks":{}},"back":[{"today":{}}],"forward":[]}],"tree":{"pane":{"_0":"\#(tree)"}},"focus":"\#(pane)"}"#
        }
        UserDefaults.standard.set(Data(#"{"tabs":[\#(tab(tree: pane)),\#(tab(tree: lost))],"active":1}"#.utf8), forKey: key)
        tabs = OpenTabs(isKept: true)
        tabs.load(for: vault)
        XCTAssertEqual(routes, [.tasks], "a broken tab is left out")
        XCTAssertEqual(tabs.front.back, [.today])
        XCTAssertEqual(tabs.active, 0)
    }
}
