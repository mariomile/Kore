import QuartzCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Writes a MotionLog for everything a touch (on the Mac, a click, a key, the
/// pointer or the wheel) sets moving, for the flow tests that fail on a lost
/// frame. On only with `-KoreMotionProbe <file>`; without it nothing is
/// installed.
///
/// `-KoreMotionProbeStall <ms>` keeps the main thread busy that long shortly
/// after each touch: the test of the check itself (MotionCheckTests).
@MainActor
enum MotionProbe {
    private static let path = UserDefaults.standard.string(forKey: "KoreMotionProbe")
    private static let stall = UserDefaults.standard.double(forKey: "KoreMotionProbeStall")
    private static var log: MotionLog?
    private static var lastInput: UInt64 = 0
    private static var sampler: MainThreadSampler?
    /// Processor time the main thread had used when its turn began.
    private static var wokeCPU: UInt64 = 0
    /// The stacks of each stretch over a frame, by its place in the log.
    private static var stacks: [Int: [[UInt]]] = [:]
    private static let writer = DispatchQueue(label: "kore.motion.writer", qos: .utility)
    /// Where the finger went down, until it moves away from there.
    private static var down: CGPoint?

    static func start() {
        guard let path, !path.isEmpty else { return }
        // The clock restarts with the machine: an older run's times could pass for this one's.
        try? FileManager.default.removeItem(atPath: path)
        MainThreadWatch.shared.install()
        MainThreadWatch.shared.onStretch = heard
        let sampler = MainThreadSampler()
        MainThreadWatch.shared.onWake = {
            wokeCPU = cpu()
            sampler.turnBegan()
        }
        Self.sampler = sampler
        wokeCPU = cpu()
        listen()
    }

    /// What a person did, on either device.
    private enum Input {
        case down(CGPoint)
        case moved(CGPoint)
        case up
        /// A key or a menu's row: it asks and is answered in one turn.
        case press
        /// Neither a tap nor the start of one: two fingers, a wheel, a pointer passing by.
        case other
    }

    private static func saw(_ input: Input) {
        let first = log == nil
        if first {
            // What this turn did before the touch is not the motion's.
            MainThreadWatch.shared.reset()
            wokeCPU = cpu()
        }
        // Read after the reset, or a turn that starts here would miss its own tap.
        let now = DispatchTime.now().uptimeNanoseconds
        if first { log = MotionLog(began: now) }
        lastInput = now
        switch input {
        case .down(let point):
            down = point
        case .moved(let point):
            // UIKit's own slop: closer than this, a tap is still a tap.
            if let from = down, hypot(point.x - from.x, point.y - from.y) > 10 { down = nil }
        case .up:
            if down != nil { log?.taps.append(now) }
            stallIfAsked()
        case .press:
            log?.taps.append(now)
            stallIfAsked()
        case .other:
            down = nil
        }
    }

    /// The end of a turn of the main thread. The log closes here and nowhere
    /// else, so a turn that runs past the end is in it, however long it was.
    private static func heard(at: UInt64, ms: Double) {
        let stretch = MotionLog.Stretch(at: at, wall: ms, cpu: Double(cpu() - wokeCPU) / 1_000_000)
        let ran = sampler?.turnEnded() ?? []
        guard var log, let path else { return }
        log.stretches.append(stretch)
        if stretch.wall > MotionLog.frame { stacks[log.stretches.count - 1] = ran }
        let over = lastInput + UInt64(MotionLog.settle * 1_000_000_000)
        guard DispatchTime.now().uptimeNanoseconds >= over else {
            self.log = log
            return wake(at: over)
        }
        self.log = nil
        let held = stacks
        stacks = [:]
        // Off the main thread: another motion may be starting. One at a time: they share a file.
        writer.async { [log] in
            var log = log
            // Past a few looks the busiest names say only the way in.
            for (index, stacks) in held { log.stretches[index].ran = stacks.count > 12 ? MainThreadSampler.tree(stacks) : MainThreadSampler.summary(stacks) }
            MotionLog.append(log, to: path)
        }
    }

    /// Read on the main thread.
    private static func cpu() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }

    /// A resting main thread has no turns: this makes one when the motion is over.
    private static var waking = false
    private static func wake(at time: UInt64) {
        guard !waking else { return }
        waking = true
        DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: time)) { waking = false }
    }

    private static func stallIfAsked() {
        guard stall > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let end = CACurrentMediaTime() + stall / 1000
            while CACurrentMediaTime() < end {}
        }
    }
}

#if canImport(UIKit)
extension MotionProbe {
    /// Every window's touches pass here, sheets and the keyboard included.
    private static func listen() {
        guard let original = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.sendEvent(_:))),
              let watched = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.kore_sendWatchedEvent(_:))) else { return }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func saw(_ event: UIEvent) {
        guard event.type == .touches, let touches = event.allTouches, let touch = touches.first else { return }
        guard touches.count == 1 else { return saw(.other) }
        switch touch.phase {
        case .began: saw(.down(touch.location(in: nil)))
        case .moved, .stationary: saw(.moved(touch.location(in: nil)))
        case .ended: saw(.up)
        default: saw(.other)
        }
    }
}

private extension UIApplication {
    /// Exchanged with sendEvent, so the call inside is UIKit's own.
    @objc func kore_sendWatchedEvent(_ event: UIEvent) {
        MotionProbe.saw(event)
        kore_sendWatchedEvent(event)
    }
}
#else
extension MotionProbe {
    /// Every window's events pass here before they are sent. What a menu does
    /// has no event of its own, so its rows are heard where they act.
    private static func listen() {
        // Trial, to be reverted: does AppKit still work out where a window can
        // be dragged from, on each frame, once it cannot be?
        if UserDefaults.standard.bool(forKey: "KoreFixedWindow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                for window in NSApp.windows { window.isMovable = false }
                print("[motion] fixed windows: \(NSApp.windows.map(\.isMovable))")
            }
        }
        let watched: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved, .scrollWheel, .keyDown]
        _ = NSEvent.addLocalMonitorForEvents(matching: watched) { event in
            MainActor.assumeIsolated { saw(event) }
            return event
        }
        // An open menu runs a loop of its own, and only its choice sets the app moving.
        _ = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { log = nil; stacks = [:] }
        }
        _ = NotificationCenter.default.addObserver(forName: NSMenu.willSendActionNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { saw(.press) }
        }
    }

    private static func saw(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: saw(.down(NSEvent.mouseLocation))
        case .leftMouseDragged: saw(.moved(NSEvent.mouseLocation))
        case .leftMouseUp: saw(.up)
        case .keyDown: saw(.press)
        default: saw(.other)
        }
    }
}
#endif
