import AppKit
import os

/// The display's pace while something moves, and the frames it drops.
///
/// Holding the pace: on a ProMotion Mac, macOS 27 lets the panel flip
/// between 120 and 60 Hz when an app's frames do not arrive at an even
/// rhythm (FB24091347, developer.apple.com/forums/thread/840214), and
/// every flip is a visible stutter, even in a 0.2 s hover fade. A screen
/// recording pins the panel at its top rate, which is why Kore looked smooth
/// on video and not in hand. So while the user acts (a click, a key, a
/// scroll, the pointer over the window) and for a moment after, while an
/// action's animation plays, and through every live scroll, one display link
/// asks for the screen's own top rate, minimum included: the panel stays at
/// 120 Hz for the whole motion. The rest of the time no link runs and the
/// screen idles as it should. `defaults write app.kore.native.mac
/// KoreSteadyFrames -bool NO` turns the hold off, to compare on a real Mac.
///
/// Counting drops: a gap between two frames longer than one and a half of
/// them is a hitch, `[kore-native] hitch <what> <frames> <ms>` on stdout and
/// the "frames" log (Console, subsystem app.kore.native). The cadence of
/// each motion is logged too (`cadence <what> <mean ms> ±<stddev ms>`), so a
/// real Mac shows whether the panel held its rate, which a GPU-less CI
/// runner cannot.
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
    /// Frame intervals of the motion in progress, for its cadence line.
    private var intervals: [CFTimeInterval] = []
    private var monitor: Any?
    /// The action last asked for, for as long as its motion lasts.
    private var action: (name: String, until: CFTimeInterval)?
    /// The frames of one motion, for the speed log. It ends when its action
    /// does, though a moving pointer keeps the link running after it.
    private var motion = (name: String?.none, shown: 0, lost: 0)

    /// How long the pace is held after the last input: the longest of Kore's
    /// springs (arrive, 0.42 s) with room to settle.
    static let afterInput: CFTimeInterval = 0.6
    static let steadyKey = "KoreSteadyFrames"

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scrollBegan), name: NSScrollView.willStartLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(scrollEnded), name: NSScrollView.didEndLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: nil)
    }

    /// Every input the app receives holds the pace: what moves on screen
    /// moves because of one (a hover tone, a press, a row closing, a scroll).
    /// The monitor only extends a deadline and passes the event on.
    func install() {
        guard monitor == nil else { return }
        let input: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .mouseEntered, .mouseExited,
            .keyDown, .keyUp, .flagsChanged, .scrollWheel, .magnify, .swipe, .rotate, .smartMagnify,
            .beginGesture, .endGesture, .pressure,
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: input) { event in
            MainActor.assumeIsolated { FrameMeter.shared.hold(for: Self.afterInput) }
            return event
        }
    }

    /// Watches the frames for `seconds` after the action `name` starts, its
    /// animation included.
    func watch(_ name: String, for seconds: CFTimeInterval = 1) {
        what = name
        action = ("action." + name, CACurrentMediaTime() + seconds)
        hold(for: seconds)
    }

    /// Something moves for the next `seconds`, whatever started it (an input,
    /// a notice sliding in, an action's spring).
    func hold(for seconds: CFTimeInterval) {
        until = max(until, CACurrentMediaTime() + seconds)
        start()
    }

    @objc private func scrollBegan() {
        scrolls += 1
        action = nil
        if what.isEmpty { what = "scroll" }
        start()
    }

    @objc private func scrollEnded() {
        scrolls = max(0, scrolls - 1)
    }

    /// A window dragged to another screen: the link follows it, at that
    /// screen's own top rate.
    @objc private func screenChanged() {
        guard link != nil else { return }
        stop()
        start()
    }

    private func start() {
        guard link == nil, let view = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        if UserDefaults.standard.object(forKey: Self.steadyKey) as? Bool ?? true {
            let top = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: top, maximum: top, preferred: top)
        }
        link.add(to: .main, forMode: .common)
        self.link = link
        // From now: the action's own turn, before the first frame, counts.
        last = CACurrentMediaTime()
        intervals.removeAll(keepingCapacity: true)
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let frame = link.targetTimestamp - link.timestamp
        let gap = now - last
        follow(last)
        if frame > 0, gap > frame * 1.5 {
            let frames = Int((gap / frame).rounded()) - 1
            dropped += frames
            motion.lost += frames
            let ms = Int((gap * 1000).rounded())
            print("[kore-native] hitch \(label) \(frames) \(ms)")
            log.info("hitch \(self.label, privacy: .public): \(frames) frames, \(ms) ms")
        }
        if frame > 0 { intervals.append(frame) }
        motion.shown += 1
        last = now
        guard now > until else { return }
        guard scrolls == 0 else { what = "scroll"; return }
        reportCadence()
        logMotion()
        stop()
        what = ""
    }

    /// What the motion in progress is: the action's name, else input.
    private var label: String { what.isEmpty ? "input" : what }

    /// The frame that began at `time` belongs to the action under way, else
    /// to a scroll, else to the input alone.
    private func follow(_ time: CFTimeInterval) {
        let name = action.flatMap { time <= $0.until ? $0.name : nil } ?? (scrolls > 0 ? "scroll" : nil)
        if name != motion.name { logMotion() }
        motion.name = name
    }

    private func logMotion() {
        SpeedRecorder.shared.moved(motion.name, frames: motion.shown + motion.lost, lost: motion.lost)
        motion = (nil, 0, 0)
    }

    /// The panel's interval over the motion: 8.3 ms ±0 is a held 120 Hz; a
    /// mean near 12 ms or a wide spread is the panel flipping to 60.
    private func reportCadence() {
        guard intervals.count >= 8 else { return }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let spread = (intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)).squareRoot()
        let line = String(format: "%.2f ±%.2f", mean * 1000, spread * 1000)
        print("[kore-native] cadence \(label) \(line) \(intervals.count)")
        log.info("cadence \(self.label, privacy: .public): \(line, privacy: .public) ms over \(self.intervals.count) frames")
    }
}
