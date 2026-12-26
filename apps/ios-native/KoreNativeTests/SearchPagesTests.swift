import XCTest
@testable import Kore_Native

/// The pages global search names over the notes.
final class SearchPagesTests: XCTestCase {
    func testAPageIsFoundByItsNameAWordOfItOrAKeyword() {
        XCTAssertEqual(SearchPage.matching("memory"), [.memory])
        XCTAssertEqual(SearchPage.matching("Canv"), [.canvases])
        XCTAssertEqual(SearchPage.matching("deleted"), [.recentlyDeleted])
        XCTAssertEqual(SearchPage.matching("theme"), [.settingsPage(.appearance)])
        XCTAssertEqual(SearchPage.matching("sync").first, .settingsPage(.sync))
    }

    func testTheNotesStayInSight() {
        XCTAssertTrue(SearchPage.matching("").isEmpty)
        XCTAssertTrue(SearchPage.matching("recipe").isEmpty)
        XCTAssertTrue(SearchPage.matching("emory").isEmpty, "never from the middle of a word")
        XCTAssertEqual(SearchPage.matching("a").count, 3)
    }

    func testEverySettingsPageCanBeFound() {
        for page in SettingsPage.clusters.flatMap({ $0 }) + [.vault] {
            XCTAssertTrue(SearchPage.matching(page.title).contains(.settingsPage(page)), page.title)
        }
    }
}
