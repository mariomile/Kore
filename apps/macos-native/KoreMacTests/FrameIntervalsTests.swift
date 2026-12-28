import XCTest
@testable import Kore_Native

final class FrameIntervalsTests: XCTestCase {
    func testMissedRefreshChangesMeasuredCadence() {
        var samples = FrameIntervals()
        for interval in [0.0, -1, .nan, .infinity] { samples.record(interval, deliveredAfter: interval) }
        XCTAssertEqual(samples.count, 0)
        let period = 1.0 / 120
        samples.record(period, deliveredAfter: period)
        samples.record(2 * period, deliveredAfter: 2 * period)
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples.mean, 1.5 * period, accuracy: 1e-10)
        XCTAssertEqual(samples.spread, 0.5 * period, accuracy: 1e-10)
    }

    func testLateDeliveryIsVisibleEvenWithRegularDisplayTimestamps() {
        var samples = FrameIntervals()
        let period = 1.0 / 120
        for delivery in [period, 0.024, 0.002, period] {
            samples.record(period, deliveredAfter: delivery)
        }
        XCTAssertEqual(samples.spread, 0, accuracy: 1e-10)
        XCTAssertEqual(samples.longestDelivery, 0.024, accuracy: 1e-10)
    }

    func testMomentumCannotStealFramesFromATabSwitch() {
        var activity = FrameActivity()
        activity.wheel(at: 1, began: true)
        XCTAssertEqual(activity.name(at: 1.01), "scroll")
        activity.endWheel()
        activity.watch("tabSwitch", until: 2)
        activity.wheel(at: 1.95, began: false)
        XCTAssertEqual(activity.name(at: 1.96), "action.tabSwitch")
        XCTAssertEqual(activity.name(at: 2.01), "scroll")
        XCTAssertNil(activity.name(at: 2.06))
        activity.watch("open.note", until: 4)
        activity.wheel(at: 3, began: true)
        XCTAssertEqual(activity.name(at: 3.01), "scroll")
    }

    func testColdStartDelayStaysSeparateFromSteadyCadence() {
        var samples = FrameIntervals()
        let period = 1.0 / 120
        samples.record(-0.002, deliveredAfter: 0.080, first: true)
        XCTAssertEqual(samples.firstDelivery, 0.080)
        XCTAssertEqual(samples.count, 0)
        samples.record(period, deliveredAfter: period)
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples.mean, period)
        XCTAssertEqual(samples.longestDelivery, period)
        XCTAssertEqual(samples.firstDelivery, 0.080)
    }
}
