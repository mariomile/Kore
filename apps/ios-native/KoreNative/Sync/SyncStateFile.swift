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
