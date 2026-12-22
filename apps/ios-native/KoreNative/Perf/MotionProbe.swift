import UIKit

/// WIP, to be reverted: what happened, and when on the probe's clock.
func motionMark(_ what: String) { print("[mark] \(DispatchTime.now().uptimeNanoseconds) \(what)") }

/// Writes a MotionLog for everything a touch sets moving, for the flow tests
/// that fail on a lost frame. On only with `-KoreMotionProbe <file>`; without
/// it nothing is installed.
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
    /// Where the finger went down, until it moves away from there.
    private static var down: CGPoint?

    static func start() {
        guard let path, !path.isEmpty else { return }
        // The clock restarts with the machine: an older run's times could pass for this one's.
        try? FileManager.default.removeItem(atPath: path)
        freopen(path + ".changes", "w", stdout)
        setvbuf(stdout, nil, _IONBF, 0)
        MainThreadWatch.shared.install()
        MainThreadWatch.shared.onStretch = heard
        let sampler = MainThreadSampler()
        MainThreadWatch.shared.onWake = {
            wokeCPU = cpu()
            sampler.turnBegan()
        }
        Self.sampler = sampler
        wokeCPU = cpu()
        // Every window's touches pass here, sheets and the keyboard included.
        guard let original = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.sendEvent(_:))),
              let watched = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.kore_sendWatchedEvent(_:))) else { return }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func saw(_ event: UIEvent) {
        guard event.type == .touches, let touches = event.allTouches, let touch = touches.first else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if log == nil {
            log = MotionLog(began: now)
            // What this turn did before the touch is not the motion's.
            MainThreadWatch.shared.reset()
            wokeCPU = cpu()
        }
        lastInput = now
        // Two fingers are a gesture, never a tap.
        guard touches.count == 1 else { return down = nil }
        let point = touch.location(in: nil)
        switch touch.phase {
        case .began:
            down = point
        case .moved:
            // UIKit's own slop: closer than this, a tap is still a tap.
            if let from = down, hypot(point.x - from.x, point.y - from.y) > 10 { down = nil }
        case .ended:
            if down != nil { log?.taps.append(now) }
            stallIfAsked()
        default:
            break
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
        // Off the main thread: another motion may be starting.
        DispatchQueue.global(qos: .utility).async { [log] in
            var log = log
            for (index, stacks) in held { log.stretches[index].ran = MainThreadSampler.summary(stacks) + (log.stretches[index].wall > 30 ? MainThreadSampler.tree(stacks) : []) }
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

private extension UIApplication {
    /// Exchanged with sendEvent, so the call inside is UIKit's own.
    @objc func kore_sendWatchedEvent(_ event: UIEvent) {
        MotionProbe.saw(event)
        kore_sendWatchedEvent(event)
    }
}
