import AppKit
import os

/// Frames dropped on the real display while something moves: after each
/// key action (ActionSignpost) and through every live scroll. A display link
/// at the screen's own rate (120 Hz on ProMotion) runs only then, so the
/// screen idles the rest of the time. A gap longer than one and a half
/// frames is a hitch: `[kore-native] hitch <what> <frames> <ms>` on stdout
/// and the "frames" log (Console, subsystem app.kore.native), so a real Mac
/// shows where Kore misses its 8.3 ms, which a GPU-less CI runner cannot.
@MainActor
final class FrameMeter: NSObject {
    static let shared = FrameMeter()

    /// Frames missed since launch, the bench's per-action count.
    private(set) var dropped = 0
    private let log = Logger(subsystem: "app.kore.native", category: "frames")
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var what = ""
    private var until: CFTimeInterval = 0
    private var scrolls = 0

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scrollBegan), name: NSScrollView.willStartLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(scrollEnded), name: NSScrollView.didEndLiveScrollNotification, object: nil)
    }

    /// Watches the frames for `seconds` after the action `name` starts, its
    /// animation included.
    func watch(_ name: String, for seconds: CFTimeInterval = 1) {
        what = name
        until = max(until, CACurrentMediaTime() + seconds)
        start()
    }

    @objc private func scrollBegan() {
        scrolls += 1
        if what.isEmpty { what = "scroll" }
        start()
    }

    @objc private func scrollEnded() {
        scrolls = max(0, scrolls - 1)
    }

    private func start() {
        guard link == nil, let view = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        // From now: the action's own turn, before the first frame, counts.
        last = CACurrentMediaTime()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let frame = link.targetTimestamp - link.timestamp
        let gap = now - last
        if frame > 0, gap > frame * 1.5 {
            let frames = Int((gap / frame).rounded()) - 1
            dropped += frames
            let ms = Int((gap * 1000).rounded())
            print("[kore-native] hitch \(what) \(frames) \(ms)")
            log.info("hitch \(self.what, privacy: .public): \(frames) frames, \(ms) ms")
        }
        last = now
        guard now > until else { return }
        guard scrolls == 0 else { what = "scroll"; return }
        link.invalidate()
        self.link = nil
        what = ""
    }
}
