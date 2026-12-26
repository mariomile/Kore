import Foundation

/// One piece of media at a time across the app's notes (Tauri's playback.ts):
/// whatever starts claims playback and what played before stops (a file
/// pauses, a video goes back to its poster).
@MainActor enum MacPlayback {
    /// What plays now, or played last and has not let go.
    private(set) static weak var owner: AnyObject?
    private static var stop: (() -> Void)?

    static func claim(_ next: AnyObject, stop: @escaping () -> Void) {
        let previous = owner === next ? nil : self.stop
        owner = next
        self.stop = stop
        previous?()
    }

    /// `who` stopped on its own (closed, paused, ended).
    static func release(_ who: AnyObject) {
        guard owner === who else { return }
        owner = nil
        stop = nil
    }
}
