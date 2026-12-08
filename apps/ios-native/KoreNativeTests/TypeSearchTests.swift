import XCTest
@testable import Kore_Native

final class TypeSearchTests: XCTestCase {
    func testEmptyQueryKeepsEveryRow() {
        XCTAssertTrue(TypeSearch.matches(TypeSearch.words("   "), title: "Atlas", cells: []))
    }

    func testEveryWordMustAppearInTitleOrCells() {
        let words = TypeSearch.words("atlas progress")
        XCTAssertTrue(TypeSearch.matches(words, title: "Atlas", cells: ["In progress", "Ada"]))
        XCTAssertFalse(TypeSearch.matches(words, title: "Atlas", cells: ["Done"]))
    }

    func testIgnoresCaseAndAccents() {
        XCTAssertTrue(TypeSearch.matches(TypeSearch.words("CAFE"), title: "Note", cells: ["Café Müller"]))
        XCTAssertTrue(TypeSearch.matches(TypeSearch.words("müller"), title: "Mueller? no: Muller", cells: []))
    }

    func testCellsOnlyMatch() {
        XCTAssertTrue(TypeSearch.matches(TypeSearch.words("lovelace"), title: "Coffee", cells: ["Ada Lovelace"]))
    }
}
