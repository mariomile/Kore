import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The longest stretch the main thread went without returning to its run
/// loop: from waking up to going back to sleep. Every stretch over 50 ms goes
/// to the speed log with the action it fell in, and to stdout as `main_stall`;
/// the bench's drivers read the longest of their run, and MotionProbe, when a
/// flow test turns it on, hears each one.
@MainActor
final class MainThreadWatch {
    static let shared = MainThreadWatch()
    private var observer: CFRunLoopObserver?
    private var woke: UInt64 = 0
    private(set) var longest: Double = 0
    /// When the main thread last did more than a blink's worth of work.
    private var busy: UInt64 = 0
    /// Called on the main thread as each stretch starts, and as it ends with
    /// when it started (uptime, ns) and how long it was (ms).
    var onWake: (() -> Void)?
    var onStretch: ((_ at: UInt64, _ ms: Double) -> Void)?

    func install() {
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.max) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.heard(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        woke = DispatchTime.now().uptimeNanoseconds
    }

    private func heard(_ activity: CFRunLoopActivity) {
        let now = DispatchTime.now().uptimeNanoseconds
        if activity == .afterWaiting { woke = now; onWake?(); return }
        guard woke > 0 else { return }
        let ms = Double(now - woke) / 1_000_000
        onStretch?(woke, ms)
        woke = 0
        longest = max(longest, ms)
        if ms > Self.blink { busy = now }
        guard ms > SpeedRecorder.stall else { return }
        if onScreen { SpeedRecorder.shared.stalled(ms: ms) }
        print(String(format: "[kore-native] main_stall %.2f at %.0f", ms, ProcessInfo.msSinceStart()))
    }

    /// A key, a scroll or an animation takes longer than this; a caret's blink does not.
    private static let blink: Double = 2

    /// Returns once nobody has kept the main thread busy for `rest`: work
    /// nobody waits for goes on from there. `limit` ends the wait on a page
    /// that never rests.
    func quiet(for rest: Duration = .seconds(1), limit: Duration = .seconds(30)) async {
        let clock = ContinuousClock(), end = clock.now + limit
        while !Task.isCancelled, clock.now < end {
            let now = DispatchTime.now().uptimeNanoseconds
            // Asked from inside a long stretch: it counts before it ends.
            if woke > 0, Double(now - woke) / 1_000_000 > Self.blink { busy = now }
            let idle = Duration.nanoseconds(Int64(now - busy))
            if idle >= rest { return }
            try? await Task.sleep(for: rest - idle)
        }
    }

    /// iOS wakes Kore in the background to sync: nobody waits for that work.
    private var onScreen: Bool {
        #if canImport(UIKit)
        UIApplication.shared.applicationState != .background
        #else
        true
        #endif
    }

    /// A stretch under way starts again from here: what came before (the
    /// keyboard opening, say) is not the next driver's.
    func reset() {
        longest = 0
        if woke > 0 { woke = DispatchTime.now().uptimeNanoseconds }
    }
}
