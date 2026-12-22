import Foundation
import os

/// Ends the extension's process once a share is safe and the sheet gone. iOS
/// may keep it for minutes, and while it does, it gives the wake's answer to
/// this process rather than to Kore (`ShareWake`).
enum SheetProcess {
    /// The sheet leaves within a second of Save.
    private static let sheetLeaves: TimeInterval = 1.5
    /// How long a request takes to reach iOS, which goes on with it alone.
    private static let handOver: TimeInterval = 0.3
    private static let sheets = OSAllocatedUnfairLock(initialState: 0)

    /// How many sheets this process has shown.
    static var opened: Int { sheets.withLock { $0 } }
    static func sheetOpened() { sheets.withLock { $0 += 1 } }

    /// Off the main thread. A sheet opened since `opened` keeps the process.
    static func end(after saved: Date, opened: Int, waking asked: ShareWake.Asked?) {
        Thread.sleep(forTimeInterval: max(0, sheetLeaves - Date.now.timeIntervalSince(saved)))
        asked?.leave()
        Thread.sleep(forTimeInterval: handOver)
        if self.opened == opened { exit(0) }
    }
}
