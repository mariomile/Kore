import XCTest
@testable import Kore_Native

final class FrameIntervalsTests: XCTestCase {
    func testMissedRefreshChangesMeasuredCadence() {
        var samples = FrameIntervals()
        for interval in [0.0, -1, .nan, .infinity] { samples.add(interval) }
        XCTAssertEqual(samples.count, 0)
        let period = 1.0 / 120
        samples.add(period)
        samples.add(2 * period)
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples.mean, 1.5 * period, accuracy: 1e-10)
        XCTAssertEqual(samples.spread, 0.5 * period, accuracy: 1e-10)
    }
}
