import XCTest
@testable import Kore_Native

/// The Incoming backlinks ⋯ sorts (core's backlink-sort.ts).
final class BacklinkSortTests: XCTestCase {
    private func link(_ title: String, mentions: Int, day: Int) -> Backlink {
        Backlink(note: NoteSummary(path: title + ".md", title: title, preview: "", modified: .distantPast, folder: ""), context: "",
                 mentions: mentions, date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400))
    }

    /// A long line that links here is cut between words, never inside a link.
    func testALongLineIsQuotedFromItsStart() {
        XCTAssertEqual(Vault.quote("Moor the boats"), "Moor the boats")
        XCTAssertEqual(Vault.quote("Moor the boats at the quay", limit: 11), "Moor the…")
        XCTAssertEqual(Vault.quote("Moor the boats, see [[Harbour plan]] first", limit: 28), "Moor the boats, see…")
        XCTAssertEqual(Vault.quote("See [[Harbour plan]] before the tide", limit: 27), "See [[Harbour plan]]…")
    }

    func testPickFlipsTheActiveFieldAndStartsOthersNaturally() {
        XCTAssertEqual(BacklinkSort.pick("date-desc", .date), "date-asc")
        XCTAssertEqual(BacklinkSort.pick("date-asc", .date), "date-desc")
        XCTAssertEqual(BacklinkSort.pick("date-desc", .title), "title-asc")
        XCTAssertEqual(BacklinkSort.pick("title-asc", .mentions), "mentions-desc")
    }

    func testSorted() {
        let a = link("Alpha", mentions: 1, day: 3), b = link("beta", mentions: 4, day: 1), c = link("Gamma", mentions: 2, day: 2)
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "date-desc").map(\.note.title), ["Alpha", "Gamma", "beta"])
        XCTAssertEqual(BacklinkSort.sorted([c, b, a], by: "title-asc").map(\.note.title), ["Alpha", "beta", "Gamma"])
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "mentions-desc").map(\.note.title), ["beta", "Gamma", "Alpha"])
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "mentions-asc").map(\.note.title), ["Alpha", "Gamma", "beta"])
    }
}
