import AppKit
import os

/// The display's pace while something moves, and the frames it drops.
///
/// Holding the pace: on a ProMotion Mac, macOS 27 lets the panel flip
/// between 120 and 60 Hz when an app's frames do not arrive at an even
/// rhythm (FB24091347, developer.apple.com/forums/thread/840214), and
/// every flip is a visible stutter. So while the user acts and for a moment
/// after, while an action's animation plays, and through every live scroll,
/// one display link on the window in use asks for the screen's own top rate,
/// minimum included. Asking does not guarantee it. The rest of the time no
/// link runs and the screen idles. `defaults write app.kore.native.mac
/// KoreSteadyFrames -bool NO` turns the hold off, to compare on a real Mac.
///
/// Counting drops: a gap between two frames longer than one and a half of
/// them is a hitch, `[kore-native] hitch <what> <frames> <ms>` on stdout and
/// the "frames" log (Console, subsystem app.kore.native). The cadence of
/// each motion is logged too (`cadence <what> <mean ms> ±<stddev ms>`), from
/// the time that passed between frames, dropped ones included.
@MainActor
final class FrameMeter: NSObject {
    static let shared = FrameMeter()

    /// Frames missed since launch, the bench's per-action count.
    private(set) var dropped = 0
    private let log = Logger(subsystem: "app.kore.native", category: "frames")
    private var link: CADisplayLink?
    private weak var linkedView: NSView?
    private var last: CFTimeInterval = 0
    private var lastDelivery: CFTimeInterval = 0
    private var firstTick = true
    private var until: CFTimeInterval = 0
    private var activity = FrameActivity()
    /// Frame intervals of the motion in progress, for its cadence line.
    private var intervals = FrameIntervals()
    private var monitor: Any?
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
        center.addObserver(self, selector: #selector(scrollBegan(_:)), name: NSScrollView.willStartLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(scrollEnded), name: NSScrollView.didEndLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(screenChanged(_:)), name: NSWindow.didChangeScreenNotification, object: nil)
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
            MainActor.assumeIsolated { self.input(event) }
            return event
        }
    }

    private func input(_ event: NSEvent) {
        let now = CACurrentMediaTime()
        if event.type == .scrollWheel {
            activity.wheel(at: now, began: event.phase.contains(.began))
        } else if event.type == .keyDown || event.type == .leftMouseDown {
            activity.endWheel()
        }
        until = max(until, now + Self.afterInput)
        start(in: event.window)
    }

    /// Watches the frames for `seconds` after the action `name` starts, its
    /// animation included.
    func watch(_ name: String, for seconds: CFTimeInterval = 1) {
        activity.watch(name, until: CACurrentMediaTime() + seconds)
        hold(for: seconds)
    }

    /// Something moves for the next `seconds`, whatever started it (an input,
    /// a notice sliding in, an action's spring).
    func hold(for seconds: CFTimeInterval, in window: NSWindow? = nil) {
        until = max(until, CACurrentMediaTime() + seconds)
        start(in: window)
    }

    @objc private func scrollBegan(_ notification: Notification) {
        activity.beginScroll()
        start(in: (notification.object as? NSScrollView)?.window)
    }

    @objc private func scrollEnded() {
        activity.endScroll()
    }

    /// A window dragged to another screen: the link follows it, at that
    /// screen's own top rate.
    @objc private func screenChanged(_ notification: Notification) {
        guard link != nil, let window = notification.object as? NSWindow, linkedView?.window === window else { return }
        logMotion()
        stop()
        start(in: window)
    }

    private func start(in window: NSWindow? = nil) {
        guard let view = (window ?? NSApp.keyWindow ?? NSApp.mainWindow)?.contentView else { return }
        if link != nil {
            guard linkedView !== view else { return }
            // A link bound to a hidden window can stop ticking before its
            // deadline. The next interaction must follow the new window.
            logMotion()
            stop()
        }
        linkedView = view
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        if UserDefaults.standard.object(forKey: Self.steadyKey) as? Bool ?? true, !FullScreenTrial.shared.applies(.pace) {
            let top = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: top, maximum: top, preferred: top)
        }
        link.add(to: .main, forMode: .common)
        self.link = link
        // From now: the action's own turn, before the first frame, counts.
        last = CACurrentMediaTime()
        lastDelivery = last
        firstTick = true
    }

    private func stop() {
        link?.invalidate()
        link = nil
        linkedView = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard self.link === link else { return }
        let now = link.timestamp
        let delivery = CACurrentMediaTime()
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
        // The first timestamp follows start() at an arbitrary fraction of a frame.
        intervals.record(gap, deliveredAfter: delivery - lastDelivery, first: firstTick)
        lastDelivery = delivery
        firstTick = false
        motion.shown += 1
        last = now
        guard now > until else { return }
        guard !activity.live else { return }
        logMotion()
        stop()
    }

    /// What the motion in progress is: the action's name, else input.
    private var label: String { motion.name.map { $0.hasPrefix("action.") ? String($0.dropFirst(7)) : $0 } ?? "input" }

    /// The frame that began at `time` belongs to the action under way, else
    /// to a scroll, else to the input alone.
    private func follow(_ time: CFTimeInterval) {
        let name = activity.name(at: time)
        if name != motion.name { logMotion() }
        motion.name = name
    }

    private func logMotion() {
        guard motion.shown > 0 else { return }
        reportCadence()
        intervals = FrameIntervals()
        SpeedRecorder.shared.moved(motion.name, frames: motion.shown + motion.lost, lost: motion.lost)
        motion = (nil, 0, 0)
    }

    private func reportCadence() {
        if let first = intervals.firstDelivery, motion.name == "scroll" {
            let ms = String(format: "%.2f", first * 1000)
            print("[kore-native] scroll firstDeliveryMs \(ms)")
            log.info("scroll first delivery \(ms, privacy: .public) ms")
        }
        guard intervals.count >= 8 || (motion.name == "scroll" && intervals.count > 0) else { return }
        let line = String(format: "%.2f ±%.2f", intervals.mean * 1000, intervals.spread * 1000)
        let peak = String(format: "%.2f", intervals.longestDelivery * 1000)
        print("[kore-native] cadence \(label) \(line) \(intervals.count) peakDeliveryMs \(peak)")
        log.info("cadence \(self.label, privacy: .public): \(line, privacy: .public) ms over \(self.intervals.count) frames, peak delivery gap \(peak, privacy: .public) ms")
    }
}

/// A new gesture takes over from an action. Residual momentum from an
/// earlier gesture must not cancel a tab switch or note open.
struct FrameActivity {
    private var action: (name: String, until: CFTimeInterval)?
    private var wheelUntil: CFTimeInterval = 0
    private var scrolls = 0
    var live: Bool { scrolls > 0 }

    mutating func watch(_ name: String, until deadline: CFTimeInterval) {
        action = ("action." + name, deadline)
    }

    mutating func beginScroll() {
        scrolls += 1
        action = nil
    }

    mutating func endScroll() { scrolls = max(0, scrolls - 1) }

    mutating func wheel(at time: CFTimeInterval, began: Bool) {
        if began { action = nil }
        // Some wheels never send an AppKit live scroll notification.
        wheelUntil = time + 0.1
    }

    mutating func endWheel() { wheelUntil = 0 }

    func name(at time: CFTimeInterval) -> String? {
        if let action, time <= action.until { return action.name }
        return live || time < wheelUntil ? "scroll" : nil
    }
}

/// Online population variance, bounded even when the pointer never stops.
struct FrameIntervals {
    private(set) var count = 0
    private(set) var mean: CFTimeInterval = 0
    private var squaredDeviation: Double = 0
    var spread: Double { count == 0 ? 0 : (squaredDeviation / Double(count)).squareRoot() }

    /// A regular display clock can still reach the main thread late.
    private(set) var longestDelivery: CFTimeInterval = 0

    /// Time from a cold link start to its first callback, separate from cadence.
    private(set) var firstDelivery: CFTimeInterval?

    mutating func record(_ gap: CFTimeInterval, deliveredAfter delivery: CFTimeInterval, first: Bool = false) {
        if first {
            firstDelivery = delivery
            return
        }
        guard gap > 0, gap.isFinite else { return }
        if delivery.isFinite { longestDelivery = max(longestDelivery, delivery) }
        count += 1
        let delta = gap - mean
        mean += delta / Double(count)
        squaredDeviation += delta * (gap - mean)
    }
}
