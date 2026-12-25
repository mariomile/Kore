import UIKit
import os

/// When each step of a share happened: a signpost for Instruments, which CI
/// also reads with `log stream --signpost` (`ci/share-timing.py`).
enum ShareTiming {
    enum Step: String {
        /// iOS made the sheet.
        case opened
        /// The form is made, not yet drawn.
        case made
        /// What was shared is known.
        case read
        /// The form is on screen, with Save working.
        case drawn
        /// Save was asked for.
        case save
        /// The share is safe in the inbox, and the sheet says so.
        case saved
    }

    private static let signposter = OSSignposter(subsystem: "app.kore.native.share", category: .pointsOfInterest)

    /// The time since the process started tells a cold sheet from one that
    /// opens in a process still there from the last share.
    static func mark(_ step: Step) {
        let name = step.rawValue, sinceStart = Int(ProcessInfo.msSinceStart())
        signposter.emitEvent("share", "\(name, privacy: .public) \(sinceStart, privacy: .public)")
    }

    /// Marks the form drawn, once `ready`: the tick after the one that found
    /// it in its window comes with that frame handed to the screen.
    @MainActor static func markDrawn(in view: UIView, ready: @escaping () -> Bool) {
        let watch = FrameWatch(view: view, ready: ready)
        CADisplayLink(target: watch, selector: #selector(FrameWatch.tick)).add(to: .main, forMode: .common)
    }

    @MainActor private final class FrameWatch: NSObject {
        private weak var view: UIView?
        private let ready: () -> Bool
        private var found = false

        init(view: UIView, ready: @escaping () -> Bool) {
            self.view = view
            self.ready = ready
        }

        @objc func tick(_ link: CADisplayLink) {
            guard let view else { return link.invalidate() }
            if found {
                ShareTiming.mark(.drawn)
                link.invalidate()
            }
            found = view.window != nil && ready()
        }
    }
}
