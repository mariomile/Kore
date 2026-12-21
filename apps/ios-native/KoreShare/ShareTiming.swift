import os

/// When each step of a share happened: a signpost for Instruments, which CI
/// also reads with `log stream --signpost` (`ci/share-timing.py`).
enum ShareTiming {
    enum Step: String {
        /// iOS made the sheet.
        case opened
        /// What was shared is known.
        case read
        /// The form is on screen, with Save working.
        case drawn
        /// Save was asked for.
        case save
        /// The share is safe in the inbox, and the sheet says so.
        case saved
        /// The sheet has left the screen.
        case closed
    }

    private static let signposter = OSSignposter(subsystem: "app.kore.native.share", category: .pointsOfInterest)

    /// The time since the process started tells a cold sheet from one that
    /// opens in a process still there from the last share.
    static func mark(_ step: Step) {
        let name = step.rawValue, sinceStart = Int(Perf.msSinceProcessStart())
        signposter.emitEvent("share", "\(name, privacy: .public) \(sinceStart, privacy: .public)")
    }
}
