import XCTest
@testable import Kore_Native

/// Every page of Kore and of Settings can be opened from the palette, and a
/// search says which ones it names without hiding the notes.
@MainActor
final class PalettePagesTests: XCTestCase {
    private func note(_ title: String) -> NoteSummary {
        NoteSummary(path: title + ".md", title: title, preview: "", modified: .distantPast, folder: "")
    }

    func testEverySettingsPageIsInThePalette() {
        XCTAssertEqual(Set(PaletteCommand.allCases.compactMap(\.settingsPage)), Set(SettingsSheet.Page.allCases))
    }

    func testAPageIsFoundByItsNameFirstThenByItsWords() {
        XCTAssertEqual(PaletteCommand.pages(matching: "act"), [.activity])
        XCTAssertEqual(PaletteCommand.pages(matching: "Usage"), [.insights])
        XCTAssertEqual(PaletteCommand.pages(matching: "browser"), [.browser])
        XCTAssertEqual(PaletteCommand.pages(matching: "base").first, .bases)
        XCTAssertEqual(PaletteCommand.pages(matching: "sync"), [.syncSettings])
        XCTAssertEqual(PaletteCommand.pages(matching: ""), [])
    }

    func testAShortSearchLeavesRoomForTheNotes() {
        XCTAssertEqual(PaletteCommand.pages(matching: "a").count, 3)
    }

    func testReturnOpensAPageOnlyOnItsWholeName() {
        let notes = [note("Outdoor activity ideas")]
        XCTAssertEqual(PaletteCommand.page(named: "activity", over: notes), .activity)
        XCTAssertNil(PaletteCommand.page(named: "activ", over: notes))
        XCTAssertNil(PaletteCommand.page(named: "activity", over: [note("Activity")]), "the note of that name goes first")
        XCTAssertNil(PaletteCommand.page(named: "sync", over: []), "a page of Settings never comes before the notes")
    }
}
