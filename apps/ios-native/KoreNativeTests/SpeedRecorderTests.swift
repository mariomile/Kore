import XCTest
@testable import Kore_Native

/// The speed log on this device: what reaches the file, and what never may.
final class SpeedRecorderTests: XCTestCase {
    private var file: URL!
    private var uptime: UInt64 = 1_000_000_000_000
    private var now = Date(timeIntervalSince1970: 1_798_000_000)

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)/speed.json")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    private func recorder(version: String = "1.2") -> SpeedRecorder {
        SpeedRecorder(file: file, version: version, device: "iPhone18,1", system: "27.1.0", now: { self.now }, uptime: { self.uptime })
    }

    private func wait(ms: Double) { uptime += UInt64(ms * 1_000_000) }

    private func saved() throws -> SpeedFile { try JSONDecoder().decode(SpeedFile.self, from: Data(contentsOf: file)) }

    private func rows(_ action: SpeedAction) throws -> [SpeedFile.Entry] { try saved().rows.filter { $0.action == action } }

    private func count(_ action: SpeedAction) throws -> Int { try rows(action).flatMap(\.buckets.values).reduce(0, +) }

    func testANoteOpenCountsUnderItsSize() throws {
        let log = recorder()
        log.measured("note_open_frame", ms: 40, bytes: 19_999)
        log.measured("note_open_frame", ms: 60, bytes: 20_000)
        log.measured("note_open_frame", ms: 80, bytes: 100_000)
        log.measured("note_open_frame", ms: 312.5, bytes: 100_001)
        log.flush()
        XCTAssertEqual(try [.noteSmall, .noteMedium, .noteLarge].map(count), [1, 2, 1])
        XCTAssertEqual(try rows(.noteLarge).first?.worst, 312.5)
    }

    func testAddsUpAcrossLaunchesAndKeepsVersionsApart() throws {
        let first = recorder()
        first.measured("save", ms: 3)
        first.flush()
        let second = recorder()
        second.measured("save", ms: 5)
        second.flush()
        let updated = recorder(version: "1.3")
        updated.measured("save", ms: 4)
        updated.flush()
        let found = try rows(.save)
        XCTAssertEqual(found.map(\.version), ["1.2", "1.3"])
        XCTAssertEqual(found.map { $0.buckets.values.reduce(0, +) }, [2, 1])
        XCTAssertEqual(found.first?.worst, 5)
    }

    func testAStallNamesTheActionItFellIn() throws {
        let log = recorder()
        log.began("action.open.tasks")
        wait(ms: 120)
        log.stalled(ms: 120)
        log.measured("action.open.tasks", ms: 121)
        wait(ms: 5_000)
        log.stalled(ms: 70)
        log.stalled(ms: 50)
        log.flush()
        XCTAssertEqual(try rows(.stall).map(\.during), [nil, .pageTasks])
        XCTAssertEqual(try count(.stall), 2)
    }

    func testALaunchFromTheBackgroundIsNotALaunch() throws {
        let log = recorder()
        log.launched(prewarmed: false)
        wait(ms: 3_600_000)
        log.measured("launch_first_frame", ms: 3_600_400)
        log.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAPrewarmedLaunchCountsOnlyItsOwnPart() throws {
        let log = recorder()
        log.launched(prewarmed: true)
        wait(ms: 300)
        log.measured("launch_first_frame", ms: 900_000)
        log.flush()
        XCTAssertEqual(try saved().rows.map(\.action), [.launchOwn])
        XCTAssertEqual(try rows(.launchOwn).first?.worst, 300)
    }

    func testFramesOfANotesAnimationGoWithItsSize() throws {
        let log = recorder()
        log.measured("note_open_frame", ms: 40, bytes: 300_000)
        log.moved("note_open_frame", frames: 120, lost: 3)
        log.flush()
        let row = try XCTUnwrap(rows(.noteLarge).first)
        XCTAssertEqual([row.frames, row.lost], [120, 3])
    }

    func testKeepsThirtyDays() throws {
        let log = recorder()
        for _ in 0..<35 {
            log.measured("save", ms: 3)
            log.flush()
            now += 86_400
        }
        XCTAssertEqual(try rows(.save).count, 30)
    }

    /// Hard rule: numbers and fixed names only. The marker goes in everywhere
    /// a caller could slip a string, and none of it comes out.
    func testNothingFromANoteReachesTheFile() throws {
        let marker = "Zanzibar"
        let log = recorder()
        for timer in [marker, "note_open \(marker)", "action.open.\(marker)", "action.\(marker)", "save"] {
            log.began(timer)
            wait(ms: 90)
            log.stalled(ms: 90)
            log.measured(timer, ms: 90, bytes: marker.utf8.count)
            log.moved(timer, frames: 60, lost: 1)
        }
        log.reported(.systemCrash, ms: 0, count: 1, on: now, version: "1.2 \(marker)")
        log.flush()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.localizedCaseInsensitiveContains(marker))
        // Every word in the file is one of the format's own.
        let known = Set(SpeedAction.allCases.map(\.rawValue)
            + ["format", "device", "system", "floor", "step", "rows", "day", "version", "action", "during", "buckets", "worst", "frames", "lost", "iPhone"])
        let words = Set(text.split { !$0.isLetter }.map(String.init))
        XCTAssertEqual(words.subtracting(known), [])
    }

    func testRecordingAKeystrokeCostsAFractionOfAFrame() {
        let log = recorder()
        let started = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<10_000 { log.measured("keystroke", ms: 7) }
        let each = Double(DispatchTime.now().uptimeNanoseconds - started) / 10_000 / 1_000
        print(String(format: "[speed] %.2f µs a record", each))
        XCTAssertLessThan(each, 100)
    }
}
