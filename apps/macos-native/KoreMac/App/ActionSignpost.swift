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
        afterPage { Perf.shared.end(key, bytes: name == "open.note" ? openedBytes : nil) }
    }

    /// A page is on its way in the next turn (`KeptPages`): the action that
    /// asked for it ends when the page is on screen, not when the click is answered.
    static var pageComing = false

    private static func afterPage(_ body: @escaping @MainActor () -> Void) {
        afterCommit { if pageComing { afterPage(body) } else { body() } }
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

    /// Runs `body` in the turn after the one that is about to be drawn: the
    /// frame just asked for reaches the screen first.
    static func nextTurn(_ body: @escaping @MainActor () -> Void) {
        afterCommit { DispatchQueue.main.async { body() } }
    }
}
