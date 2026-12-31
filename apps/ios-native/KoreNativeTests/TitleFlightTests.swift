import SwiftUI
import XCTest
@testable import Kore_Native

/// The titles that travel when a page of notes changes layout.
@MainActor
final class TitleFlightTests: XCTestCase {
    private let page = CGRect(x: 0, y: 0, width: 400, height: 600)
    private let look = TitleFlight.Look(font: .body)

    private var landed: (() -> Void)?

    override func setUp() async throws {
        // A test machine can have Reduce Motion on.
        UserDefaults.standard.set(true, forKey: "KoreFullMotion")
    }

    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "KoreFullMotion") }

    private func flight() -> TitleFlight {
        let flight = TitleFlight()
        flight.isHeld = true
        // With no page drawn a move ends the moment it starts.
        flight.fly = { move, landed in
            move()
            self.landed = landed
        }
        return flight
    }

    /// Titles one under the other, `gap` apart.
    private func column(_ paths: [String], gap: CGFloat = 30, x: CGFloat = 0) -> [String: TitleFlight.Mark] {
        Dictionary(uniqueKeysWithValues: paths.enumerated().map { index, path in
            (path, .init(title: path, look: look, frame: CGRect(x: x, y: CGFloat(index) * gap, width: 100, height: 20)))
        })
    }

    func testTheNewLayoutShowsOnlyOnceTheOldTitlesAreRead() {
        let flight = flight()
        var shown = 0
        flight.change { shown += 1 }
        XCTAssertEqual(shown, 0)
        XCTAssertTrue(flight.asks)
        flight.read(column(["a", "b"]), in: page)
        XCTAssertEqual(shown, 1)
        XCTAssertEqual(flight.away, ["a", "b"], "the flyers draw them, not the layout")
    }

    func testOnlyTitlesBothLayoutsShowTravel() {
        let flight = flight()
        flight.change {}
        flight.read(column(["a", "b", "c"]), in: page)
        flight.read(column(["c", "a", "d"], x: 200), in: page)
        XCTAssertEqual(Set(flight.flyers.map(\.id)), ["a", "c"])
        XCTAssertEqual(flight.away, ["a", "c"], "one with nowhere to go is not kept hidden")
        XCTAssertTrue(flight.flyers.allSatisfy { $0.mark.frame.minX == 200 })
        landed?()
        XCTAssertFalse(flight.asks)
        XCTAssertTrue(flight.away.isEmpty && flight.flyers.isEmpty, "the layout draws them again")
    }

    /// SwiftUI reads the page once more before it lays the new layout out.
    func testTheOldPlacesReadAgainAreNotWhereToFly() {
        let flight = flight()
        flight.change {}
        flight.read(column(["a", "b"]), in: page)
        flight.read(column(["a", "b"]), in: page)
        XCTAssertNil(landed, "nothing moved yet")
        flight.read(column(["a", "b"], x: 200), in: page)
        XCTAssertNotNil(landed)
        XCTAssertTrue(flight.flyers.allSatisfy { $0.mark.frame.minX == 200 })
    }

    func testAskedAgainOnTheWayTheyKeepFlying() {
        let flight = flight()
        flight.change {}
        flight.read(column(["a"]), in: page)
        flight.read(column(["a"], x: 200), in: page)
        landed = nil
        flight.read(column(["a"], x: 200), in: page)
        XCTAssertNil(landed, "a second flight to the same place would end at once")
        XCTAssertTrue(flight.asks)
    }

    func testTitlesOutOfSightStay() {
        let flight = flight()
        flight.change {}
        flight.read(column((0..<100).map(String.init)), in: page)
        XCTAssertEqual(flight.flyers.count, 20, "600 points hold 20 of them")
    }

    func testNoMoreThanAnEyeFollows() {
        let flight = flight()
        flight.change {}
        flight.read(column((0..<100).map(String.init), gap: 5), in: page)
        XCTAssertEqual(flight.flyers.map(\.id), (0..<TitleFlight.limit).map(String.init), "the first ones, from the top")
    }

    func testAnOrderedLayoutSaysWhereTheNextOneOpens() {
        let flight = flight()
        var opening: String?
        flight.change(keepsPlace: true) { opening = flight.opening }
        flight.read(column(["b", "c"]), in: page)
        XCTAssertEqual(opening, "b")

        let board = self.flight()
        board.change { opening = board.opening }
        board.read(column(["b", "c"]), in: page)
        XCTAssertNil(opening, "a board has no first note")
    }

    func testWithReduceMotionNothingFliesOrFadesButAnOrderedLayoutKeepsItsPlace() {
        let calm = flight()
        calm.reducesMotion = { true }
        var shown = 0
        calm.change { shown += 1 }
        XCTAssertEqual(shown, 1)
        XCTAssertFalse(calm.asks)
        XCTAssertEqual(calm.changes, 0, "the page does not fade")

        var opening: String?
        calm.change(keepsPlace: true) { opening = calm.opening }
        XCTAssertTrue(calm.asks, "the old titles are read first")
        calm.read(column(["b", "c"]), in: page)
        XCTAssertEqual(opening, "b")
        XCTAssertFalse(calm.asks)
        XCTAssertTrue(calm.flyers.isEmpty)
        XCTAssertEqual(calm.changes, 0)
    }

    func testAnotherPickOnTheWayGoesOnFromThere() {
        let flight = flight()
        flight.change {}
        flight.read(column(["a", "b"]), in: page)
        flight.read(column(["a", "b"], x: 200), in: page)
        let firstLanded = landed
        var shown = false
        flight.change { shown = true }
        flight.read(column(["a", "b", "c"], x: 200), in: page)
        XCTAssertTrue(shown)
        XCTAssertEqual(Set(flight.flyers.map(\.id)), ["a", "b", "c"], "no title twice")
        flight.read(column(["b"], x: 50), in: page)
        XCTAssertEqual(flight.flyers.map(\.mark.frame.minX), [50])
        firstLanded?()
        XCTAssertTrue(flight.asks, "the first flight's end is not the second's")
    }

    func testTwoPicksBeforeTheFirstIsReadShowTheLast() {
        let flight = flight()
        var shown: [String] = []
        flight.change { shown.append("board") }
        flight.change { shown.append("grid") }
        flight.read(column(["a"]), in: page)
        XCTAssertEqual(shown, ["grid"])
    }

    func testTitlesWithNowhereToGoComeBack() async throws {
        let flight = flight()
        flight.change {}
        flight.read(column(["a"]), in: page)
        flight.read([:], in: page)
        XCTAssertEqual(flight.away, ["a"], "the new layout may still be on its way")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(flight.asks)
        XCTAssertTrue(flight.away.isEmpty && flight.flyers.isEmpty)
    }

    func testWithNoPageItOnlyShows() {
        let flight = TitleFlight()
        var shown = false
        flight.change { shown = true }
        XCTAssertTrue(shown)
        XCTAssertFalse(flight.asks)
    }
}
