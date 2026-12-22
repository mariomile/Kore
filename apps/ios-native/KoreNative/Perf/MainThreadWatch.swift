import Foundation

/// The stretches the main thread goes without returning to its run loop: from
/// waking up to going back to sleep, Core Animation's commit included. Every
/// stretch over 50 ms is logged as `main_stall`, the bench drivers read the
/// longest of their run, and MotionProbe hears each one.
@MainActor
final class MainThreadWatch {
    static let shared = MainThreadWatch()
    private var observer: CFRunLoopObserver?
    private var woke: UInt64 = 0
    private var wokeCPU: UInt64 = 0
    private(set) var longest: Double = 0
    /// Called as each stretch starts, and as it ends, on the main thread.
    var onWake: (() -> Void)?
    var onStretch: ((MotionLog.Stretch) -> Void)?

    func install() {
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.max) { _, activity in
            MainActor.assumeIsolated { MainThreadWatch.shared.heard(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        begin()
    }

    private func begin() {
        woke = DispatchTime.now().uptimeNanoseconds
        wokeCPU = Self.cpu()
    }

    /// Processor time the main thread has used. Read on the main thread.
    private static func cpu() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }

    private func heard(_ activity: CFRunLoopActivity) {
        if activity == .afterWaiting { begin(); onWake?(); return }
        guard woke > 0 else { return }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - woke) / 1_000_000
        let stretch = MotionLog.Stretch(at: woke, wall: ms, cpu: Double(Self.cpu() - wokeCPU) / 1_000_000)
        woke = 0
        longest = max(longest, ms)
        if ms > 50 { print(String(format: "[kore-native] main_stall %.2f at %.0f", ms, Perf.msSinceProcessStart())) }
        onStretch?(stretch)
    }

    /// A stretch under way starts again from here: what came before (the
    /// keyboard opening, say) is not the next driver's.
    func reset() {
        longest = 0
        if woke > 0 { begin() }
    }
}
