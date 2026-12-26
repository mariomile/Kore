import Foundation

/// Ends the extension's process once a share is safe and the sheet gone. iOS
/// may keep it for minutes, and while it does, it gives the wake's answer to
/// this process rather than to Kore (`ShareWake`).
@MainActor
enum SheetProcess {
    /// The sheet leaves within a second of Save. With `handOver`, well within
    /// the time Kore Cloud holds its answer (`ShareWake.hold`).
    private nonisolated static let sheetLeaves: TimeInterval = 1.5
    /// How long a request takes to reach iOS, which goes on with it alone.
    private nonisolated static let handOver: TimeInterval = 0.3
    private static var opened = 0
    /// The sheet on screen, the last opened, by its number.
    private(set) static var sheet: Int?

    /// The number of the sheet now opening.
    static func open() -> Int {
        opened += 1
        sheet = opened
        return opened
    }

    static func close(_ closing: Int?) { if sheet == closing { sheet = nil } }

    /// Off the main thread, for a share saved from `saver`: a sheet opened
    /// since then keeps the process until it closes.
    nonisolated static func end(after saved: Date, from saver: Int?, waking asked: ShareWake.Asked?) {
        func isOver() -> Bool { MainActor.assumeIsolated { sheet == nil || sheet == saver } }
        Thread.sleep(forTimeInterval: max(0, sheetLeaves - Date.now.timeIntervalSince(saved)))
        while true {
            while !DispatchQueue.main.sync(execute: isOver) { Thread.sleep(forTimeInterval: 0.5) }
            asked?.leave()
            Thread.sleep(forTimeInterval: handOver)
            // On the main thread, where a sheet opens: none can in between.
            DispatchQueue.main.sync { if isOver() { exit(0) } }
        }
    }
}
