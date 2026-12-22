import XCTest
import SwiftUI
@testable import Kore_Native

/// The held tab bar: which tab a finger is on, and where its menu stands.
@MainActor
final class TabHoldTests: XCTestCase {
    private static let screen = CGSize(width: 402, height: 874)

    /// An iPhone's bar: Daily, Notes and Tasks side by side, Notes with a recent.
    private func bar() -> (hold: TabHold, opened: () -> [AppTab]) {
        final class Opened { var tabs: [AppTab] = [] }
        let hold = TabHold(), opened = Opened()
        for (i, tab) in [AppTab.daily, .all, .tasks].enumerated() {
            hold.frames[.tab(tab)] = CGRect(x: 20 + CGFloat(i) * 64, y: 784, width: 64, height: 48)
        }
        hold.bar = CGRect(x: 16, y: 780, width: 370, height: 56)
        hold.menus[.tab(.all)] = [QuickItem(id: "a", title: "A", icon: "Note") {}]
        hold.onTab = { opened.tabs.append($0) }
        return (hold, { opened.tabs })
    }

    func testSlidingAlongTheBarOpensEachTab() {
        let (hold, opened) = bar()
        hold.began(at: CGPoint(x: 52, y: 808))
        hold.moved(to: CGPoint(x: 116, y: 808))
        hold.moved(to: CGPoint(x: 180, y: 836))
        XCTAssertEqual(opened(), [.daily, .all, .tasks], "each tab opens under the finger, a little low on the glass too")
    }

    func testRisingToARowPastTheNextTabKeepsTheTab() {
        let (hold, opened) = bar()
        hold.began(at: CGPoint(x: 116, y: 825))
        // Over Tasks' corner on the way up.
        hold.moved(to: CGPoint(x: 150, y: 786))
        hold.moved(to: CGPoint(x: 160, y: 776))
        hold.moved(to: CGPoint(x: 200, y: 740))
        XCTAssertEqual(opened(), [.all], "heading for a row of Notes never opens Tasks on the way")
        XCTAssertEqual(hold.slot, .tab(.all), "and Notes' menu stays")
    }

    func testVoiceOverOpensNoEmptyMenu() {
        let (hold, _) = bar()
        hold.present(.tab(.tasks))
        XCTAssertFalse(hold.open, "Tasks has no recents to show")
        hold.present(.tab(.all))
        XCTAssertTrue(hold.open, "Notes has")
    }

    func testTheMenuStandsOverTheBarInsideTheScreen() {
        let place = TabHoldOverlay.place(tab: CGRect(x: 20, y: 784, width: 64, height: 48), rail: false, in: Self.screen)
        XCTAssertEqual(place.menu.leading, Tokens.screenMargin, "never off the left edge")
        XCTAssertEqual(place.menu.bottom, 90 + Tokens.space2, "just over the tab")
        XCTAssertEqual(place.pill.leading, 52, "the pill is centred on the tab")
    }

    func testTheMenuStandsBesideTheRailOnIPad() {
        let size = CGSize(width: 820, height: 1180)
        let high = TabHoldOverlay.place(tab: CGRect(x: 16, y: 100, width: 48, height: 64), rail: true, in: size)
        XCTAssertEqual(high.menu.leading, 64 + Tokens.space3, "beside the rail, never over it")
        XCTAssertEqual(high.menu.top, 100, "a high tab's menu grows down from it")
        XCTAssertEqual(high.menuAlignment, .topLeading)
        let low = TabHoldOverlay.place(tab: CGRect(x: 16, y: 1000, width: 48, height: 48), rail: true, in: size)
        XCTAssertEqual(low.menu.bottom, 132, "a low one's grows up")
        XCTAssertEqual(low.menuAlignment, .bottomLeading)
    }
}
