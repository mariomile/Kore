import AppKit

/// Every key action is one signpost interval (Instruments, Points of
/// Interest, "kore"): from the moment it is asked for to the end of the run
/// loop turn that commits it to the screen, the turn SwiftUI applies the
/// change in. The same interval is the `[kore-native] action.<name> <ms>`
/// line the bench and its frame budgets read (ci/frame-budgets.json).
@MainActor
enum ActionSignpost {
    static func begin(_ name: String) {
        let key = "action." + name
        Perf.shared.begin(key)
        FrameMeter.shared.watch(name)
        openedBytes = nil
        afterCommit { Perf.shared.end(key, bytes: name == "open.note" ? openedBytes : nil) }
    }

    /// The size of the note this turn's page read, for the speed log.
    static var openedBytes: Int?

    /// Runs `body` last of the turn's before-waiting observers, after Core
    /// Animation's commit (order 2,000,000): the change has been laid out and drawn.
    static func afterCommit(_ body: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            MainActor.assumeIsolated(body)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
