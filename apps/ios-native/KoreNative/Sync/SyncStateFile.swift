import Foundation

/// The one way the three sync engines keep their small JSON records on disk
/// (Kore Cloud notes, Kore Cloud files, GitHub). Each keeps its own format,
/// cursor and rules; this only encodes and writes, atomically, and says
/// when that failed, so a record is marked clean only once it is on disk.
enum SyncStateFile {
    /// Saves `value` when `dirty`, clearing the flag only after the write
    /// worked: a failed save is tried again by the next one, and the record
    /// on disk is never older than a "saved" in memory claims. False when it
    /// could not be written.
    @discardableResult
    static func save<Value: Encodable>(_ value: Value, to file: URL, dirty: inout Bool, label: String) -> Bool {
        guard dirty else { return true }
        do {
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            dirty = false
            return true
        } catch {
            print("[kore-native] \(label) sync record not saved, retrying next time: \(error.localizedDescription)")
            return false
        }
    }
}

/// A file's date, which each sync engine keeps with what the file held to
/// skip, next time, a file nobody wrote since.
enum FileDate {
    /// Disks count in steps, up to two seconds long (FAT).
    static let step: TimeInterval = 2

    /// The date to keep, asked for before the file is read. 0, no date, while
    /// it is so fresh that a later write could get the same one: the next
    /// sync reads the file once more.
    static func kept(_ modified: Date, now: Date = Date()) -> Int64 {
        abs(modified.timeIntervalSince(now)) <= step ? 0 : ms(modified)
    }

    /// Whether the file still has the date that was `kept`.
    static func isKept(_ kept: Int64?, _ modified: Date) -> Bool { kept != 0 && kept == ms(modified) }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}

/// A flag file a sync engine keeps beside its record (outgoing deletions
/// held until the user's yes). The safe answer wins when the disk can't
/// follow: a hold that could not be written still holds in memory, and one
/// that could not be cleared is still on disk.
struct SyncFlag {
    let file: URL
    private var notKept = false

    init(file: URL) { self.file = file }

    var isOn: Bool {
        get { notKept || FileManager.default.fileExists(atPath: file.path) }
        set {
            do {
                if newValue {
                    try Data().write(to: file, options: .atomic)
                } else if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
                notKept = false
            } catch {
                print("[kore-native] sync flag \(file.lastPathComponent) not \(newValue ? "set" : "cleared"): \(error.localizedDescription)")
                if newValue { notKept = true }
            }
        }
    }
}
