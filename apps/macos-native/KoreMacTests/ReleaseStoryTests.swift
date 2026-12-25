import XCTest
@testable import Kore_Native

/// The update card's reading of CHANGELOG.md and of the update feed.
final class ReleaseStoryTests: XCTestCase {
    func testASectionGivesHeadlineAndPicture() throws {
        let stories = ReleaseStory.parse("""
        ## 0.3.0 (2026-12-20)

        > Faster notes and a new card

        ### New
        - **[SplitRight] Drop a tab:** drag it onto a pane.
        ![light](https://example.com/tab-light.jpg) ![dark](https://example.com/tab-dark.jpg)

        ![](https://github.com/mariomile/Kore/releases/download/t/whats-new.jpg)

        ## 0.2.9 (2026-12-19)

        ### New
        - **[SplitRight] Panes:** two notes side by side.
        ![light](https://example.com/panes-light.jpg) ![dark](https://example.com/panes-dark.jpg)

        ## 0.2.8 (2026-12-18)

        ### Fixed
        - The cursor no longer jumps.
        """)
        XCTAssertEqual(stories.map(\.version), ["0.3.0", "0.2.9", "0.2.8"])
        XCTAssertEqual(stories.map(\.headline), ["Faster notes and a new card", "Panes", "The cursor no longer jumps."])
        XCTAssertEqual(stories.map { $0.heroURL?.lastPathComponent }, ["whats-new.jpg", nil, nil], "the release's own picture, never a highlight's")
        XCTAssertEqual(stories.map { $0.highlight?.picture.dark.lastPathComponent }, ["tab-dark.jpg", "panes-dark.jpg", nil])
    }

    func testTheButtonRestartsOnlyIntoAVersionThatIsHere() {
        XCTAssertEqual(WhatsNewAction(waiting: false, ready: false), .close)
        XCTAssertEqual(WhatsNewAction(waiting: true, ready: false), .wait)
        XCTAssertEqual(WhatsNewAction(waiting: true, ready: true), .restart)
    }

    func testOptionArrowsWalkTheVersions() throws {
        func step(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> Int? {
            VersionKeys.step(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                                            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
        }
        // An arrow's own event also carries these two.
        XCTAssertEqual(try step(123, [.option, .numericPad, .function]), 1)
        XCTAssertEqual(try step(124, [.option, .numericPad, .function]), -1)
        XCTAssertNil(try step(124, [.numericPad, .function]), "→ alone turns the page")
        XCTAssertNil(try step(124, [.command, .option]))
        XCTAssertNil(try step(126, .option))
    }

    func testTheBundledChangelogTellsTheCurrentVersion() throws {
        let story = try XCTUnwrap(ReleaseStory.installed)
        XCTAssertFalse(story.headline.isEmpty)
        XCTAssertFalse(ReleaseTour(WhatsNew.releases.filter { $0.version == story.version }).stops.isEmpty)
    }
}
