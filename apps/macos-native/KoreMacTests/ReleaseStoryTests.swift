import XCTest
@testable import Kore_Native

/// The update card's and What's new's reading of CHANGELOG.md.
final class ReleaseStoryTests: XCTestCase {
    func testATitledSectionGivesHeadlineIconsAndPicture() throws {
        let md = """
        ## 0.3.0 (2026-12-20)

        > Faster notes and a new card

        ### New
        - **[SplitRight] Drop a tab:** drag it onto a pane.
        - **Plain title:** no icon given.
        ### Fixed
        - **[Lock] No prompts:** the keychain stays quiet.

        ![](https://github.com/mariomile/Kore/releases/download/t/whats-new.jpg)

        ## 0.2.9 (2026-12-19)

        ### Fixed
        - The cursor no longer jumps.
        """
        let stories = ReleaseStory.parse(md)
        XCTAssertEqual(stories.map(\.version), ["0.3.0", "0.2.9"])
        let first = try XCTUnwrap(stories.first)
        XCTAssertEqual(first.date, "2026-12-20")
        XCTAssertEqual(first.headline, "Faster notes and a new card")
        XCTAssertEqual(first.items, [
            .init(icon: "SplitRight", title: "Drop a tab", detail: "Drag it onto a pane."),
            .init(icon: "Sparkles", title: "Plain title", detail: "No icon given."),
            .init(icon: "Lock", title: "No prompts", detail: "The keychain stays quiet."),
        ])
        XCTAssertEqual(first.heroURL?.lastPathComponent, "whats-new.jpg")
        // An older section without the extras still reads.
        XCTAssertEqual(stories[1].headline, "The cursor no longer jumps.")
        XCTAssertEqual(stories[1].items.first?.icon, "Check")
        XCTAssertNil(stories[1].heroURL)
    }

    func testTheBundledChangelogTellsTheCurrentVersion() throws {
        let story = try XCTUnwrap(ReleaseStory.bundled.first { $0.version == WhatsNew.version })
        XCTAssertFalse(story.headline.isEmpty)
        XCTAssertFalse(story.items.isEmpty)
        XCTAssertLessThanOrEqual(story.items.count, ReleaseStory.maxItems)
    }
}
