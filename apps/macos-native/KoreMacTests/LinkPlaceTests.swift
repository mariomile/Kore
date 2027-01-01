import XCTest
@testable import Kore_Native

/// A link opens its page where it is, and with ⌘ beside or in another tab.
@MainActor
final class LinkPlaceTests: XCTestCase {
    private let trip = MacRoute.note("Trip.md"), plan = MacRoute.note("Plan.md"), budget = MacRoute.note("Budget.md")

    private func session(on page: MacRoute) -> MacSession {
        let session = MacSession()
        session.go(page)
        return session
    }

    func testAClickOpensThePageInPlaceAndBackReturns() {
        let session = session(on: trip)
        session.follow(plan, in: .here)
        XCTAssertEqual(session.tabs.all.map(\.route), [plan])
        XCTAssertTrue(session.tabs.canGoBack)
    }

    func testAnotherTabLeavesThePageInItsOwn() {
        let session = session(on: trip)
        let first = session.tabs.front.id
        session.follow(plan, in: .tab)
        XCTAssertEqual(session.tabs.all.map(\.route), [trip, plan])
        XCTAssertEqual(session.route, plan, "it comes to the front")
        XCTAssertEqual(session.tabs.all[0].id, first)
    }

    func testAPageAlreadyInATabIsNotOpenedTwice() {
        let session = session(on: trip)
        session.follow(plan, in: .tab)
        session.follow(trip, in: .tab)
        XCTAssertEqual(session.tabs.all.map(\.route), [trip, plan])
        XCTAssertEqual(session.route, trip)
    }

    func testCommandOpensBesideThenInThePaneOnTheRight() {
        let session = session(on: trip)
        let left = session.tabs.front.focus
        session.follow(plan, in: .beside)
        XCTAssertEqual(session.tabs.all.count, 1)
        XCTAssertEqual(session.tabs.all[0].panes.map(\.route), [trip, plan])
        session.tabs.front.focus(left)
        session.follow(budget, in: .beside)
        XCTAssertEqual(session.tabs.all[0].panes.map(\.route), [trip, budget], "the pane on the right takes it")
        XCTAssertTrue(session.tabs.canGoBack, "and Back brings the other back")
        session.tabs.front.focus(left)
        session.follow(budget, in: .beside)
        XCTAssertEqual(session.tabs.all[0].panes.count, 2, "already beside: it takes the focus")
        XCTAssertEqual(session.route, budget)
    }

    func testALinkToItsOwnPageMakesNoSecondCopy() {
        let session = session(on: trip)
        session.follow(trip, in: .beside)
        session.follow(trip, in: .tab)
        XCTAssertEqual(session.tabs.all.map(\.panes.count), [1])
    }

    func testALinkToTodayFindsTheTabHoldingItAsADay() {
        let session = session(on: .day(Date()))
        session.follow(plan, in: .tab)
        session.follow(.today, in: .tab)
        XCTAssertEqual(session.tabs.all.count, 2, "no second tab for today")
        XCTAssertEqual(session.tabs.active, 0, "it comes to the front")
        session.follow(.today, in: .beside)
        XCTAssertEqual(session.tabs.front.panes.count, 1, "nor a second pane")
    }

    func testADailyNoteNamedByItsPathIsItsDayNotASecondCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("link-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MacSession()
        session.open(folder, remember: false)
        session.go(.today)
        let today = try XCTUnwrap(session.store?.daily.path(for: session.clock.today))
        session.follow(plan, in: .tab)
        session.follow(.note(today), in: .tab)
        XCTAssertEqual(session.tabs.all.map(\.route), [.today, plan])
        XCTAssertEqual(session.route, .today)
    }

    func testALinkOpenedLaterKeepsTheClicksOwnPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("link-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MacSession()
        session.open(folder, remember: false)
        session.openLink("2020-01-02", in: .beside)
        XCTAssertEqual(session.tabs.all.map(\.panes.count), [2], "no key is held now, as after a peek has closed")
        session.openLink("2020-01-03", in: .tab)
        XCTAssertEqual(session.tabs.all.count, 2)
    }

    func testAZoomedPaneGivesWayToTheLinkFollowed() {
        let session = session(on: trip)
        let left = session.tabs.front.focus
        session.follow(plan, in: .beside)
        session.tabs.front.toggleZoom(session.tabs.all[0].focus)
        XCTAssertNotNil(session.tabs.all[0].zoomed)
        session.follow(trip, in: .beside)
        XCTAssertEqual(session.tabs.all[0].focus, left)
        XCTAssertNil(session.tabs.all[0].zoomed, "the page the link went to shows")
        session.tabs.front.toggleZoom(left)
        session.follow(plan, in: .tab)
        XCTAssertNil(session.tabs.all[0].zoomed)
    }

    func testTheSettingTurnsBesideOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "kore-links-\(UUID().uuidString)"))
        XCTAssertEqual(LinkPlace.clicked(command: false, defaults: defaults), .here)
        XCTAssertEqual(LinkPlace.clicked(command: true, defaults: defaults), .beside, "on until turned off")
        defaults.set(false, forKey: LinkPlace.besideKey)
        XCTAssertEqual(LinkPlace.clicked(command: true, defaults: defaults), .tab)
        XCTAssertEqual(LinkPlace.clicked(command: false, defaults: defaults), .here)
    }
}
