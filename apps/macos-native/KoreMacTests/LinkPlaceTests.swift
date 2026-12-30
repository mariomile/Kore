import XCTest
@testable import Kore_Native

/// A link opens its page in another tab, and with ⌘ beside: the page it is in stays.
@MainActor
final class LinkPlaceTests: XCTestCase {
    private let trip = MacRoute.note("Trip.md"), plan = MacRoute.note("Plan.md"), budget = MacRoute.note("Budget.md")

    private func session(on page: MacRoute) -> MacSession {
        let session = MacSession()
        session.go(page)
        return session
    }

    func testAClickOpensAnotherTabAndThePageStaysInItsOwn() {
        let session = session(on: trip)
        let first = session.tabs[session.active].id
        session.follow(plan, in: .tab)
        XCTAssertEqual(session.tabs.map(\.route), [trip, plan])
        XCTAssertEqual(session.route, plan, "it comes to the front")
        XCTAssertEqual(session.tabs[0].id, first)
    }

    func testAPageAlreadyInATabIsNotOpenedTwice() {
        let session = session(on: trip)
        session.follow(plan, in: .tab)
        session.follow(trip, in: .tab)
        XCTAssertEqual(session.tabs.map(\.route), [trip, plan])
        XCTAssertEqual(session.route, trip)
    }

    func testCommandOpensBesideThenInThePaneOnTheRight() {
        let session = session(on: trip)
        let left = session.tabs[session.active].focus
        session.follow(plan, in: .beside)
        XCTAssertEqual(session.tabs.count, 1)
        XCTAssertEqual(session.tabs[0].panes.map(\.route), [trip, plan])
        session.focusPane(left)
        session.follow(budget, in: .beside)
        XCTAssertEqual(session.tabs[0].panes.map(\.route), [trip, budget], "the pane on the right takes it")
        XCTAssertTrue(session.canGoBack, "and Back brings the other back")
        session.focusPane(left)
        session.follow(budget, in: .beside)
        XCTAssertEqual(session.tabs[0].panes.count, 2, "already beside: it takes the focus")
        XCTAssertEqual(session.route, budget)
    }

    func testALinkToItsOwnPageMakesNoSecondCopy() {
        let session = session(on: trip)
        session.follow(trip, in: .beside)
        session.follow(trip, in: .tab)
        XCTAssertEqual(session.tabs.map(\.panes.count), [1])
    }

    func testTheSettingTurnsBesideOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "kore-links-\(UUID().uuidString)"))
        XCTAssertEqual(LinkPlace.clicked(command: false, defaults: defaults), .tab)
        XCTAssertEqual(LinkPlace.clicked(command: true, defaults: defaults), .beside, "on until turned off")
        defaults.set(false, forKey: LinkPlace.besideKey)
        XCTAssertEqual(LinkPlace.clicked(command: true, defaults: defaults), .tab)
    }
}
