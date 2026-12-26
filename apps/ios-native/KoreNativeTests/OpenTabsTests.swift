import XCTest
import SwiftUI
@testable import Kore_Native

/// The tabs, and what each has open.
@MainActor
final class OpenTabsTests: XCTestCase {
    func testOpeningATabLeavesTheOthersWhereTheyWere() {
        let tabs = OpenTabs()
        tabs.tasks.append("a task")
        tabs.open(.all, NavigationPath(["a note"]))
        XCTAssertEqual(tabs.tab, .all)
        XCTAssertEqual([tabs.daily.count, tabs.all.count, tabs.tasks.count], [0, 1, 1])
    }

    /// A tap on the open tab, already on its first screen, must not write its
    /// path again: that alone redrew the app for 235 ms.
    func testATabOnItsFirstScreenIsLeftAlone() {
        let tabs = OpenTabs()
        var redrawn = false
        withObservationTracking { _ = tabs.daily } onChange: { redrawn = true }
        XCTAssertFalse(tabs.popToRoot(.daily))
        XCTAssertFalse(redrawn)
        tabs.daily.append("settings")
        XCTAssertTrue(tabs.popToRoot(.daily))
        XCTAssertTrue(tabs.daily.isEmpty)
    }
}
