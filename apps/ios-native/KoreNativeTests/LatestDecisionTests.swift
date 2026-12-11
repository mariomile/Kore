import XCTest
@testable import Kore_Native

/// Mirrors packages/core/src/markdown/latest-decision.test.ts.
final class LatestDecisionTests: XCTestCase {
    func testReadsTheLastListItemUnderTheDecisionsHeading() {
        let note = [
            "---",
            "type: project",
            "---",
            "# Kore Cloud",
            "## Decisions",
            "- Not end-to-end encrypted.",
            "  - nested detail",
            "- **GitHub** becomes backup only, see [[Sync|the sync note]]. ^abc123",
            "## Later",
            "- not a decision",
        ].joined(separator: "\n")
        XCTAssertEqual(LatestDecision.of(note), "GitHub becomes backup only, see the sync note.")
    }

    func testFallsBackToTheLastParagraphAndTakesTheLastDecisionHeading() {
        let note = [
            "## Decisioni",
            "old",
            "## Key decisions",
            "First paragraph.",
            "",
            "Agencies first,",
            "SMBs through them.",
            "### Sub heading inside",
            "still in the section",
        ].joined(separator: "\n")
        XCTAssertEqual(LatestDecision.of(note), "still in the section")
    }

    func testHasNoneWithoutADecisionHeadingOrWithAnEmptySection() {
        XCTAssertNil(LatestDecision.of("# Title\n- an item"))
        XCTAssertNil(LatestDecision.of("## Decisions\n## Next\ntext"))
        XCTAssertNil(LatestDecision.of("```\n## Decisions\n- fenced\n```"))
    }

    func testALongDecisionIsCutAt220WithAnEllipsis() {
        let long = String(repeating: "word ", count: 60)
        let got = LatestDecision.of("## Decisions\n- " + long) ?? ""
        XCTAssertTrue(got.hasSuffix("…"))
        XCTAssertLessThanOrEqual((got as NSString).length, 221)
    }
}
