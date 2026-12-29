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
        hold.menu = { $0 == .tab(.all) ? HoldMenu(rows: [HoldMenu.Item(id: "a", title: "A") {}]) : HoldMenu() }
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

    func testLettingGoAfterASlideClosesTheMenu() {
        let (hold, opened) = bar()
        hold.began(at: CGPoint(x: 180, y: 808))
        hold.moved(to: CGPoint(x: 116, y: 808))
        XCTAssertEqual(hold.slot, .tab(.all), "Notes' menu shows under the finger")
        hold.ended(at: CGPoint(x: 116, y: 808))
        XCTAssertFalse(hold.open, "letting go closes it")
        XCTAssertEqual(opened(), [.tasks, .all], "on the page it slid to")
    }

    func testLettingGoOnChatOpensIt() {
        let (hold, _) = bar()
        var chats = 0
        hold.frames[.chat] = CGRect(x: 282, y: 784, width: 48, height: 48)
        hold.onChat = { chats += 1 }
        hold.began(at: CGPoint(x: 180, y: 808))
        hold.moved(to: CGPoint(x: 306, y: 808))
        XCTAssertEqual(chats, 0, "passing over it only shows its menu")
        hold.ended(at: CGPoint(x: 306, y: 808))
        XCTAssertEqual(chats, 1, "letting go there opens Chat")
        XCTAssertFalse(hold.open, "and no menu stays")
    }

    func testATapOpensWhatItCameDownOnAndNothingElse() {
        let (hold, _) = bar()
        var tapped: [TabHold.Slot] = []
        hold.frames[.chat] = CGRect(x: 282, y: 784, width: 48, height: 48)
        hold.onTap = { tapped.append($0) }
        let tasks = CGPoint(x: 180, y: 808), chat = CGPoint(x: 306, y: 808), new = CGPoint(x: 358, y: 808)
        hold.tapped(from: chat, to: chat)
        hold.tapped(from: tasks, to: tasks)
        XCTAssertEqual(tapped, [.chat, .tab(.tasks)])
        hold.tapped(from: tasks, to: chat)
        hold.tapped(from: chat, to: CGPoint(x: 306, y: 500))
        XCTAssertEqual(tapped.count, 2, "a flick along the bar or off it opens nothing")
        XCTAssertFalse(hold.open, "and no tap shows a menu")
        XCTAssertFalse(hold.claims(new), "New keeps its own touch")
    }

    func testLettingGoOfAHoldKeptStillClosesTheMenu() {
        let (hold, opened) = bar()
        let notes = CGPoint(x: 116, y: 808)
        hold.began(at: notes)
        XCTAssertEqual(hold.slot, .tab(.all), "the menu shows while the finger is down")
        hold.ended(at: notes)
        XCTAssertFalse(hold.open, "letting go closes it, without a slide too")
        XCTAssertEqual(opened(), [.all], "on the page it held")
    }

    func testLettingGoOnARowOpensIt() {
        let (hold, _) = bar()
        var picked = 0
        hold.menu = { _ in HoldMenu(add: HoldMenu.Item(id: "a", title: "New note") { picked += 1 }) }
        hold.began(at: CGPoint(x: 116, y: 808))
        hold.rowFrames["a"] = CGRect(x: 20, y: 720, width: 248, height: 44)
        hold.moved(to: CGPoint(x: 116, y: 740))
        XCTAssertEqual(hold.hovered, "a", "the row lights up under the finger")
        hold.ended(at: CGPoint(x: 116, y: 740))
        XCTAssertEqual(picked, 1, "letting go on it opens it")
        XCTAssertFalse(hold.open, "and closes the menu")
    }

    func testLettingGoOffTheMenuOnlyClosesIt() {
        let (hold, opened) = bar()
        hold.frames[.chat] = CGRect(x: 282, y: 784, width: 48, height: 48)
        hold.onChat = { XCTFail("Chat does not open") }
        hold.began(at: CGPoint(x: 306, y: 808))
        hold.moved(to: CGPoint(x: 200, y: 300))
        hold.ended(at: CGPoint(x: 200, y: 300))
        XCTAssertFalse(hold.open, "the menu is gone")
        XCTAssertEqual(opened(), [], "and nothing opened")
    }

    /// The day Daily is on decides its menu, and the hold turns the page.
    func testTheMenuIsReadBeforeThePageTurns() {
        let (hold, _) = bar()
        var steps: [String] = []
        hold.menu = { _ in steps.append("menu"); return HoldMenu() }
        hold.onTab = { _ in steps.append("page") }
        hold.began(at: CGPoint(x: 52, y: 808))
        XCTAssertEqual(steps, ["menu", "page"])
    }

    func testVoiceOverOpensTheMenuForTaps() {
        let (hold, opened) = bar()
        hold.present(.tab(.all))
        XCTAssertTrue(hold.open)
        XCTAssertFalse(hold.pressing)
        XCTAssertEqual(opened(), [], "the page stays where it was")
        hold.close()
        XCTAssertFalse(hold.open)
    }

    func testTheMenuStandsOverTheBarInsideTheScreen() {
        let place = TabHoldOverlay.place(tab: CGRect(x: 20, y: 784, width: 64, height: 48), rail: false, in: Self.screen)
        XCTAssertEqual(place.insets.leading, Tokens.screenMargin, "never off the left edge")
        XCTAssertEqual(place.insets.bottom, 90 + Tokens.space6, "just over the tab")
    }

    func testTheMenuStandsBesideTheRailOnIPad() {
        let size = CGSize(width: 820, height: 1180)
        let high = TabHoldOverlay.place(tab: CGRect(x: 16, y: 100, width: 48, height: 64), rail: true, in: size)
        XCTAssertEqual(high.insets.leading, 64 + Tokens.space3, "beside the rail, never over it")
        XCTAssertEqual(high.insets.top, 100, "a high tab's menu grows down from it")
        XCTAssertEqual(high.alignment, .topLeading)
        let low = TabHoldOverlay.place(tab: CGRect(x: 16, y: 1000, width: 48, height: 48), rail: true, in: size)
        XCTAssertEqual(low.insets.bottom, 132, "a low one's grows up")
        XCTAssertEqual(low.alignment, .bottomLeading)
    }
}
