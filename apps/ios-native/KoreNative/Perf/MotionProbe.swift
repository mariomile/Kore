import UIKit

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
    /// Where the finger went down, until it moves away from there.
    private static var down: CGPoint?

    static func start() {
        guard let path, !path.isEmpty else { return }
        // The clock restarts with the machine: an older run's times could pass for this one's.
        try? FileManager.default.removeItem(atPath: path)
        MainThreadWatch.shared.install()
        MainThreadWatch.shared.onStretch = heard
        // Every window's touches pass here, sheets and the keyboard included.
        guard let original = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.sendEvent(_:))),
              let watched = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.kore_sendWatchedEvent(_:))) else { return }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func saw(_ event: UIEvent) {
        guard event.type == .touches, let touch = event.allTouches?.first else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if log == nil {
            log = MotionLog(began: now)
            // What this turn did before the touch is not the motion's.
            MainThreadWatch.shared.reset()
        }
        lastInput = now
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

    private static func heard(_ stretch: MotionLog.Stretch) {
        log?.stretches.append(stretch)
        scheduleEnd()
    }

    /// One check at a time, at the moment the motion can be over.
    private static var checking = false
    private static func scheduleEnd() {
        guard log != nil, !checking else { return }
        checking = true
        let end = DispatchTime(uptimeNanoseconds: lastInput + UInt64(MotionLog.settle * 1_000_000_000))
        DispatchQueue.main.asyncAfter(deadline: end) {
            checking = false
            let over = lastInput + UInt64(MotionLog.settle * 1_000_000_000)
            guard DispatchTime.now().uptimeNanoseconds >= over else { return scheduleEnd() }
            guard let done = log, let path else { return }
            log = nil
            // Off the main thread: another motion may be starting.
            DispatchQueue.global(qos: .utility).async { MotionLog.append(done, to: path) }
        }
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
