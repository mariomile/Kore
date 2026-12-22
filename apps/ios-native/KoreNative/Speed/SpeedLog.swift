import Foundation

/// How long each action took on this device, as counts: one row per day, app
/// version and action, its times in buckets 5% apart and the worst one exact.
/// Counts stay a few kilobytes a day however much Kore is used, and hold no
/// trace of when in the day anything was done. `bench/speed-table.py` reads it.
struct SpeedLog: Equatable {
    struct Key: Hashable {
        /// `yyyy-MM-dd`.
        let day: String
        let version: String
        let action: SpeedAction
        /// The action a stall fell in.
        var during: SpeedAction?
    }

    struct Row: Equatable {
        /// Bucket number to how many times fell in it.
        var buckets: [Int: Int] = [:]
        var worst: Double = 0
        /// Frames the screen had while the action moved, and those Kore missed.
        var frames = 0
        var lost = 0
    }

    private(set) var rows: [Key: Row] = [:]
    var isEmpty: Bool { rows.isEmpty }

    static let floor = 0.1
    static let step = 1.05
    /// Days kept in the file.
    static let daysKept = 30

    /// The bucket `ms` falls in: from `floor * step^n` up to the next one.
    static func bucket(_ ms: Double) -> Int {
        ms <= floor ? 0 : Int(log(ms / floor) / log(step))
    }

    mutating func add(_ ms: Double, count: Int = 1, to key: Key) {
        guard ms.isFinite, ms >= 0, count > 0 else { return }
        rows[key, default: Row()].buckets[Self.bucket(ms), default: 0] += count
        rows[key]!.worst = max(rows[key]!.worst, ms)
    }

    mutating func add(frames: Int, lost: Int, to key: Key) {
        guard frames > 0 else { return }
        rows[key, default: Row()].frames += frames
        rows[key]!.lost += lost
    }

    mutating func merge(_ other: SpeedLog) {
        rows.merge(other.rows) { mine, theirs in
            Row(buckets: mine.buckets.merging(theirs.buckets, uniquingKeysWith: +), worst: max(mine.worst, theirs.worst),
                frames: mine.frames + theirs.frames, lost: mine.lost + theirs.lost)
        }
        let days = Set(rows.keys.map(\.day)).sorted().suffix(Self.daysKept)
        if let first = days.first { rows = rows.filter { $0.key.day >= first } }
    }
}

/// The file: the log, the device it was measured on, and the bucket scale.
struct SpeedFile: Codable {
    struct Entry: Codable {
        let day, version: String
        let action: SpeedAction
        let during: SpeedAction?
        let buckets: [Int: Int]
        let worst: Double
        let frames, lost: Int
    }

    /// Raised when a row or the bucket scale changes its meaning.
    static let current = 1

    var format = SpeedFile.current
    let device, system: String
    var floor = SpeedLog.floor
    var step = SpeedLog.step
    let rows: [Entry]

    init(_ log: SpeedLog, device: String, system: String) {
        self.device = device
        self.system = system
        rows = log.rows.map { key, row in
            Entry(day: key.day, version: key.version, action: key.action, during: key.during,
                  buckets: row.buckets, worst: (row.worst * 100).rounded() / 100, frames: row.frames, lost: row.lost)
        }
        .sorted { ($0.day, $0.version, $0.action.rawValue, $0.during?.rawValue ?? "") < ($1.day, $1.version, $1.action.rawValue, $1.during?.rawValue ?? "") }
    }

    var log: SpeedLog {
        var log = SpeedLog()
        for entry in rows {
            log.restore(SpeedLog.Row(buckets: entry.buckets, worst: entry.worst, frames: entry.frames, lost: entry.lost),
                        at: .init(day: entry.day, version: entry.version, action: entry.action, during: entry.during))
        }
        return log
    }
}

extension SpeedLog {
    fileprivate mutating func restore(_ row: Row, at key: Key) { rows[key] = row }
}
