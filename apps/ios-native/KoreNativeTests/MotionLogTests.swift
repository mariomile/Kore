@testable import Kore_Native
import XCTest

/// What counts as a lost frame at 120 Hz (8.3 ms each).
final class MotionLogTests: XCTestCase {
    private func ms(_ value: Double) -> UInt64 { UInt64((1000 + value) * 1_000_000) }

    private func log(taps: [Double] = [], _ stretches: [(at: Double, wall: Double, cpu: Double)]) -> MotionLog {
        MotionLog(began: ms(0), taps: taps.map(ms), stretches: stretches.map { .init(at: ms($0.at), wall: $0.wall, cpu: $0.cpu) })
    }

    func testWorkThatFitsItsFrameLosesNothing() {
        let seen = MotionLog.verdict([log([(10, 4, 4), (20, 8, 8), (30, 2, 2)])])
        XCTAssertEqual(seen.lost, 0)
        XCTAssertEqual(seen.longest, 8)
        XCTAssertEqual(seen.longestAt, 20)
    }

    func testAFrameOfThirtyMillisecondsLosesThree() {
        XCTAssertEqual(MotionLog.verdict([log([(10, 30, 30)])]).lost, 3)
    }

    /// The turn a tap ends in builds what it opens: a wait. The next is motion.
    func testTheAnswerToATapIsNotALostFrame() {
        let seen = MotionLog.verdict([log(taps: [100], [(99, 40, 40), (140, 12, 12)])])
        XCTAssertEqual(seen.answer, 40)
        XCTAssertEqual(seen.longest, 12)
        XCTAssertEqual(seen.lost, 1)
    }

    /// A busy test machine stretches the clock, not the work.
    func testAMachineThatPausesTheAppIsNotTheAppsLoss() {
        XCTAssertEqual(MotionLog.verdict([log([(10, 25, 3)])]).lost, 0)
    }

    /// A main thread waiting on a disk uses no processor and still stops all motion.
    func testAMainThreadThatWaitsLosesItsFrames() {
        XCTAssertEqual(MotionLog.verdict([log([(10, 100, 1)])]).lost, 12)
    }

    func testALogReadsBackOnlyFromItsOwnStart() {
        let path = NSTemporaryDirectory() + "motion-\(UUID().uuidString).jsonl"
        defer { try? FileManager.default.removeItem(atPath: path) }
        MotionLog.append(log([(10, 4, 4)]), to: path)
        var later = log([(10, 30, 30)])
        later.began = ms(500)
        MotionLog.append(later, to: path)
        XCTAssertEqual(MotionLog.read(path, since: ms(0)).count, 2)
        XCTAssertEqual(MotionLog.read(path, since: ms(400)).map(\.stretches.count), [1])
        XCTAssertEqual(MotionLog.read(path, since: ms(600)).count, 0)
    }
}
