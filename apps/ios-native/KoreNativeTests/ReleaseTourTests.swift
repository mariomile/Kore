import XCTest
@testable import Kore_Native

/// What's new page by page: which changes get one, and that the last page
/// holds all the others.
final class ReleaseTourTests: XCTestCase {
    private let picture = Changelog.Picture(light: URL(string: "https://example.com/light.jpg")!, dark: URL(string: "https://example.com/dark.jpg")!)

    private func pages(_ tour: ReleaseTour) -> [String] {
        tour.stops.compactMap { if case .page(let page) = $0 { "\(page.version) \(page.highlight.title)" } else { nil } }
    }

    private func rest(_ tour: ReleaseTour) -> [ReleaseTour.Rest] {
        if case .rest(let rest) = tour.stops.last { rest } else { [] }
    }

    func testAPicturedHighlightGetsAPageAndEverythingElseTheLastOne() {
        let releases = Changelog.parse("""
        ## 0.3.52 (2026-12-24)

        ### New
        - **[Search] Find a note:** search says where each note lives.
        - **[Bot] Agents:** they say why.
        - The month opens from the day.

        ### Fixed
        - The caret.
        """)
        let tour = ReleaseTour(releases) { _, highlight in highlight.title == "Find a note" ? picture : nil }
        XCTAssertEqual(pages(tour), ["0.3.52 Find a note"])
        XCTAssertEqual(rest(tour), [.init(version: "0.3.52", date: "2026-12-24", groups: [
            .init(kind: .new, lines: [.init(title: "Agents", text: "They say why."), .init(title: nil, text: "The month opens from the day.")]),
            .init(kind: .fixed, lines: [.init(title: nil, text: "The caret.")]),
        ])])
    }

    func testSkippedVersionsJoinNewestFirstWithinTheLimits() {
        func version(_ number: Int) -> String {
            "## 0.3.\(number) (2026-12-24)\n\n### New\n" + (1...5).map { "- **Item \($0):** text \(number) \($0)." }.joined(separator: "\n")
        }
        let tour = ReleaseTour(Changelog.parse([53, 52, 51].map(version).joined(separator: "\n\n"))) { _, _ in picture }
        XCTAssertEqual(pages(tour), (1...4).map { "0.3.53 Item \($0)" } + (1...4).map { "0.3.52 Item \($0)" })
        XCTAssertEqual(rest(tour).map(\.version), ["0.3.53", "0.3.52", "0.3.51"])
        XCTAssertEqual(rest(tour).map { $0.groups[0].lines.count }, [1, 1, 5], "what finds no room is on the last page")
    }

    func testOnlyFixesAreOnePageAndAFullTourHasNoLastOne() {
        let fixes = ReleaseTour(Changelog.parse("## 0.3.52 (2026-12-24)\n\n### Fixed\n- The caret.")) { _, _ in picture }
        XCTAssertEqual(fixes.stops.map(\.id), ["rest"])
        let one = ReleaseTour(Changelog.parse("## 0.3.52 (2026-12-24)\n\n### New\n- **Tables:** redrawn.")) { _, _ in picture }
        XCTAssertEqual(one.stops.map(\.id), ["0.3.52 Tables"])
    }

    func testWhatsNewOpensOnTheUpdateThenOnWhatItBrought() {
        func versions(_ numbers: ClosedRange<Int>) -> [Changelog.Release] {
            Changelog.parse(numbers.reversed().map { "## 0.2.\($0) (2026-12-24)\n\n### New\n- Change \($0)." }.joined(separator: "\n\n"))
        }
        func told(_ news: ReleaseNews) -> [[String]] { [news.fresh, news.earlier].map { $0.map(\.version) } }
        let installed = versions(48...50)
        XCTAssertEqual(told(ReleaseNews(installed: installed, coming: versions(49...52), current: "0.2.50", since: "0.2.49")),
                       [["0.2.52", "0.2.51"], ["0.2.50", "0.2.49", "0.2.48"]], "a waiting update leads, with what it skips")
        XCTAssertEqual(told(ReleaseNews(installed: installed, current: "0.2.50", since: "0.2.48")),
                       [["0.2.50", "0.2.49"], ["0.2.48"]], "after an update, everything since the last version")
        XCTAssertEqual(told(ReleaseNews(installed: installed, current: "0.2.49", since: nil)),
                       [["0.2.49"], ["0.2.48"]], "on any other day, the running version")
    }

    func testTheFeedNamesEachPicture() throws {
        let release = try XCTUnwrap(Changelog.parse("""
        ## 0.2.51 (2026-12-24)

        ### New
        - **[Search] Find in the note:** ⌘F has its own bar.
        ![light](https://example.com/a-light.jpg) ![dark](https://example.com/a-dark.jpg)
        - **Tables:** redrawn.

        ![](https://example.com/whats-new.jpg)
        """).first)
        XCTAssertEqual(release.highlights.map(\.picture?.dark.lastPathComponent), ["a-dark.jpg", nil])
        XCTAssertEqual(pages(ReleaseTour([release])), ["0.2.51 Find in the note"])
        XCTAssertEqual(ReleaseTour(reading: release).stops.map(\.id), ["rest"], "an earlier version is read as text")
    }

    func testATitleMayStartWithAnythingButAScopeIsNone() {
        let release = Changelog.parse("## 0.3.52 (2026-12-24)\n\n### New\n- **[Sym-database] ⌘F finds more:** also in tables.\n- **3 new views:** for types.\n- **sync:** a scope.").first
        XCTAssertEqual(release?.highlights.map(\.title), ["⌘F finds more", "3 new views"])
    }

    /// The same words as in scripts/whats-new.test.py: the app looks for the
    /// file that script checks.
    func testAPictureIsNamedAfterItsTitle() {
        XCTAssertEqual(ReleaseTour.slug("Kore’s own bar, in 2 taps"), "kore-s-own-bar-in-2-taps")
    }
}
