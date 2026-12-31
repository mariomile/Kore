import XCTest
@testable import Kore_Native

/// The ribbon of a note's versions: where each bar stands, what a hand
/// between two of them reads, and where it lands.
@MainActor
final class VersionScrubTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_766_491_200)

    private func version(_ id: String, _ writer: String, minutesAgo: Double, _ text: String) -> VersionScrub.Version {
        .init(id: id, date: noon.addingTimeInterval(-minutesAgo * 60), writer: writer, text: text)
    }

    private func scrub() -> VersionScrub {
        let scrub = VersionScrub()
        scrub.show([version("now", "now", minutesAgo: 0, "One two three four five.\n"),
                    version("b", "Mac", minutesAgo: 200, "One two.\n"),
                    version("d", "Claude", minutesAgo: 40, "One two three four.\n"),
                    version("a", "Mac", minutesAgo: 220, "One.\n"),
                    version("c", "Mac", minutesAgo: 60, "One two three.\n")], picking: "d")
        return scrub
    }

    func testTheyStandOldestFirstBySitting() {
        let scrub = scrub()
        XCTAssertEqual(scrub.versions.map(\.id), ["a", "b", "c", "d", "now"])
        XCTAssertEqual(scrub.sittings, [0..<2, 2..<3, 3..<4, 4..<5], "another writer, or half an hour, begins another")
        XCTAssertEqual(scrub.picked, 3)
    }

    func testAStepGoesWordByWordDownTheText() {
        let step = VersionStep(from: "Keep this line.\nOld words here.\n", to: "Keep this line.\nAll of it is written anew, twice.\nLast one.\n")
        let text = step.diff.text as NSString, end = text.length
        XCTAssertEqual(step.edge(at: 0), step.start, "the page has the first change in sight")
        XCTAssertGreaterThan(step.edge(at: 0), 0)
        XCTAssertTrue(step.words(at: step.edge(at: 0)).written.isEmpty && step.words(at: step.edge(at: 0)).gone.isEmpty, "none of it has happened")
        XCTAssertTrue(step.words(at: step.edge(at: 1)).unwritten.isEmpty, "all of it has")
        XCTAssertEqual(step.words(at: step.edge(at: 1)).written, step.diff.added)
        XCTAssertEqual(step.words(at: step.edge(at: 1)).gone, step.diff.removed)
        let half = step.words(at: step.edge(at: 0.5))
        XCTAssertFalse(half.written.isEmpty || half.unwritten.isEmpty)
        XCTAssertTrue(half.written.allSatisfy { range in half.unwritten.allSatisfy { NSMaxRange(range) <= $0.location } }, "top to bottom")
        let edges = stride(from: 0.0, through: 1, by: 0.05).map(step.edge)
        XCTAssertEqual(edges, edges.sorted())
        XCTAssertNil(step.changed(from: edges[4], to: edges[4]))
        XCTAssertEqual(step.changed(from: 0, to: end).map(NSMaxRange), (step.diff.added + step.diff.removed).map(NSMaxRange).max())
    }

    func testTheHandReadsBetweenTwoVersionsAndLandsOnTheNearest() {
        let scrub = scrub()
        XCTAssertEqual(scrub.shown, .init(into: 3, edge: nil), "at rest it says what the version changed")
        scrub.drag(to: 1.0)
        XCTAssertEqual(scrub.shown, .init(into: 2, edge: scrub.step(into: 2).start), "on b, before c begins")
        scrub.drag(to: 1.6)
        XCTAssertEqual(scrub.shown?.into, 2)
        XCTAssertEqual(scrub.nearest, 2)
        scrub.drag(to: 40)
        XCTAssertEqual(scrub.shown?.into, 4, "never past now")
        XCTAssertEqual(scrub.shown?.edge, scrub.step(into: 4).edge(at: 1))
        scrub.drag(to: 1.6)
        scrub.letGo()
        XCTAssertEqual(scrub.shown, .init(into: 2, edge: nil))
    }

    func testADragCalledOffLeavesWhatWasPicked() {
        let scrub = scrub()
        scrub.drag(to: 0.4)
        scrub.cancel()
        scrub.drag(to: 0.2)
        XCTAssertNil(scrub.hand, "the rest of it does nothing")
        scrub.letGo()
        XCTAssertEqual(scrub.picked, 3)
        scrub.drag(to: 0.2)
        XCTAssertNotNil(scrub.hand, "the next one works")
    }

    func testTheKeysGoByVersionAndBySitting() {
        let scrub = scrub()
        scrub.move(by: -1)
        XCTAssertEqual(scrub.picked, 2)
        scrub.moveSitting(by: -1)
        XCTAssertEqual(scrub.picked, 0)
        scrub.moveSitting(by: 1)
        XCTAssertEqual(scrub.picked, 1, "to its end")
        scrub.move(by: 99)
        XCTAssertEqual(scrub.picked, 4)
        scrub.moveSitting(by: 1)
        XCTAssertEqual(scrub.picked, 4)
    }

    func testTheOldestShowsItselfWithNothingBeforeIt() {
        let scrub = scrub()
        scrub.pick("a")
        XCTAssertEqual(scrub.step(into: 0).diff.text, "One.\n")
        XCTAssertNil(scrub.step(into: 0).start)
    }

    func testTheBarsFillTheRowAndAPlaceOnItIsAPlaceBetweenThem() {
        let sittings = [0..<2, 2..<3, 3..<5], shape = RibbonShape(sittings: sittings, width: 600)
        XCTAssertEqual(shape.bars.count, 5)
        XCTAssertEqual(shape.bars.first?.x, 0)
        XCTAssertEqual(shape.bars.last.map { $0.x + $0.width } ?? 0, 600, accuracy: 0.01)
        XCTAssertGreaterThan(shape.bars[2].x - shape.bars[1].x - shape.bars[1].width, shape.bars[1].x - shape.bars[0].x - shape.bars[0].width, "space parts the sittings")
        for position in [0, 0.5, 1.25, 3, 4] { XCTAssertEqual(shape.position(at: shape.x(at: position)), position, accuracy: 0.001) }
        XCTAssertEqual(shape.position(at: -20), 0)
        XCTAssertEqual(shape.position(at: 900), 4)
    }

    func testAYearOfVersionsStillFitsARow() {
        let sittings = (0..<100).map { $0 * 2..<$0 * 2 + 2 }, shape = RibbonShape(sittings: sittings, width: 340)
        XCTAssertEqual(shape.bars.count, 200)
        XCTAssertTrue(shape.bars.allSatisfy { $0.width > 0.5 })
        XCTAssertEqual(shape.bars.last.map { $0.x + $0.width } ?? 0, 340, accuracy: 0.01)
        let signed = shape.signed(sittings, width: 16)
        XCTAssertEqual(signed.last, 198..<200)
        XCTAssertTrue(zip(signed, signed.dropFirst()).allSatisfy { shape.bars[$1.lowerBound].x - shape.bars[$0.lowerBound].x >= 16 }, "no mark over another")
    }
}
