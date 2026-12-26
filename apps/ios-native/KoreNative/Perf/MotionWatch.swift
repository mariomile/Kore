import QuartzCore
import UIKit

/// The frames Kore misses while something moves on the iPhone (the Mac's
/// FrameMeter): a display link that runs through a scroll of a note and for a
/// second after an action, and never otherwise. It asks for no rate, so it
/// watches the screen's pace and does not set it.
@MainActor
final class MotionWatch: NSObject {
    static let shared = MotionWatch()
    private var link: CADisplayLink?
    private var what: String?
    private var until: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var pace: CFTimeInterval = 0
    private var frames = 0
    private var lost = 0

    /// Watches `timer`'s motion for a second from now, or until the next one starts.
    func watch(_ timer: String) {
        if what != timer { report() }
        what = timer
        until = CACurrentMediaTime() + 1
        guard link == nil else { return }
        last = 0
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        report()
        link?.invalidate()
        link = nil
        what = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let next = link.targetTimestamp - link.timestamp
        // The slower of the two paces: a screen speeding up missed nothing.
        if last > 0, max(pace, next) > 0 {
            let missed = max(0, Int(((link.timestamp - last) / max(pace, next)).rounded()) - 1)
            frames += 1 + missed
            lost += missed
        }
        (last, pace) = (link.timestamp, next)
        if link.timestamp > until { stop() }
    }

    private func report() {
        SpeedRecorder.shared.moved(what, frames: frames, lost: lost)
        (frames, lost) = (0, 0)
    }
}
