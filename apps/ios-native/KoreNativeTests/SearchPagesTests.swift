import XCTest
@testable import Kore_Native

/// The pages global search names over the notes.
final class SearchPagesTests: XCTestCase {
    func testAPageIsFoundByItsNameAWordOfItOrAKeyword() {
        XCTAssertEqual(SearchPage.all.named(by: "memory"), [.memory])
        XCTAssertEqual(SearchPage.all.named(by: "activity"), [.activity])
        XCTAssertEqual(SearchPage.all.named(by: "Canv"), [.canvases])
        XCTAssertEqual(SearchPage.all.named(by: "deleted"), [.recentlyDeleted])
        XCTAssertEqual(SearchPage.all.named(by: "theme"), [.settingsPage(.appearance)])
        XCTAssertEqual(SearchPage.all.named(by: "sync").first, .settingsPage(.sync))
    }

    func testTheNotesStayInSight() {
        XCTAssertTrue(SearchPage.all.named(by: "").isEmpty)
        XCTAssertTrue(SearchPage.all.named(by: "recipe").isEmpty)
        XCTAssertTrue(SearchPage.all.named(by: "emory").isEmpty, "never from the middle of a word")
        XCTAssertEqual(SearchPage.all.named(by: "a").count, 3)
    }

    func testEverySettingsPageCanBeFound() {
        for page in SettingsPage.allCases {
            XCTAssertTrue(SearchPage.all.named(by: page.title).contains(.settingsPage(page)), page.title)
        }
    }
}
