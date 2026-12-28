import Foundation

/// What the main thread did while something moved on screen, from the first
/// touch until everything had time to settle. The app writes it
/// (MotionProbe), a flow test reads it (KoreNativeUITests/MotionCheck.swift)
/// and fails when a frame was lost. Foundation only: both sides compile it.
struct MotionLog: Codable {
    /// How long after the last touch the main thread is still watched: Kore's
    /// longest spring (arrive, 0.42 s) with room to settle.
    static let settle = 0.7
    /// One frame at 120 Hz.
    static let frame = 1000.0 / 120

    /// A time the main thread went without returning to its run loop.
    /// `at` is on the uptime clock, which every process on the machine shares.
    struct Stretch: Codable {
        var at: UInt64
        var wall: Double
        var cpu: Double
        /// What ran in it, when it held a frame up (MainThreadSampler).
        var ran: [String] = []

        func covers(_ time: UInt64) -> Bool { at <= time && Double(time - at) <= wall * 1_000_000 }

        /// The work that counts against a frame: processor time, which a busy
        /// test machine does not stretch as it does the clock. A main thread
        /// held for over 50 ms stood still whatever held it (a disk, a lock).
        var work: Double { wall > 50 ? wall : cpu }
    }

    /// The first touch.
    var began: UInt64
    /// Touches that ended where they began: what comes in their own turn is
    /// the answer to them, before any motion.
    var taps: [UInt64] = []
    var stretches: [Stretch] = []

    struct Verdict {
        /// Frames a 120 Hz screen would have missed.
        var lost = 0
        /// The most work in one frame while things moved, in ms.
        var longest = 0.0
        /// How far after the first touch that frame was, in ms.
        var longestAt = 0.0
        /// The longest answer to a tap, in ms: a wait, not a lost frame.
        var answer = 0.0
    }

    /// Several logs are one motion the test drove in several touches.
    static func verdict(_ logs: [MotionLog]) -> Verdict {
        var verdict = Verdict()
        for log in logs {
            for stretch in log.stretches {
                if log.taps.contains(where: stretch.covers) {
                    verdict.answer = max(verdict.answer, stretch.wall)
                    continue
                }
                verdict.lost += Int(stretch.work / frame)
                if stretch.work > verdict.longest {
                    verdict.longest = stretch.work
                    verdict.longestAt = stretch.at > log.began ? Double(stretch.at - log.began) / 1_000_000 : 0
                }
            }
        }
        return verdict
    }

    // MARK: The file between the app and the test, one JSON log per line

    static func append(_ log: MotionLog, to path: String) {
        guard var line = try? JSONEncoder().encode(log) else { return }
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        do {
            try file.seekToEnd()
            try file.write(contentsOf: line)
        } catch {
            print("[kore-native] motion log: \(error.localizedDescription)")
        }
    }

    /// The logs of what began at `time` or later.
    static func read(_ path: String, since time: UInt64) -> [MotionLog] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        return data.split(separator: 0x0A)
            .compactMap { try? JSONDecoder().decode(MotionLog.self, from: Data($0)) }
            .filter { $0.began >= time }
    }
}
