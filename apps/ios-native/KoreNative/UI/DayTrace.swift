// [DEBUG-d4y5] Throwaway: what happens to a sideways swipe on Daily, line by
// line with times, into the file named by -KoreDayTrace.
import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
enum DayTrace {
    private static let file: FileHandle? = {
        guard let path = UserDefaults.standard.string(forKey: "KoreDayTrace") else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    static var on: Bool { file != nil }

    static func log(_ text: @autoclosure () -> String) {
        guard let file else { return }
        file.write(Data((String(format: "%.3f ", CACurrentMediaTime()) + text() + "\n").utf8))
    }

    static func watch(_ window: UIWindow) {
        guard on, window.gestureRecognizers?.contains(where: { $0 is Watcher }) != true else { return }
        window.addGestureRecognizer(Watcher())
        stalls.start()
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
                     UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY ?? -1
                MainActor.assumeIsolated { log("\(name.rawValue) top=\(Int(end))") }
            }
        }
    }

    private static let stalls = Stalls()

    /// Says when the main thread was kept from its frames, and for how long.
    @MainActor
    private final class Stalls: NSObject {
        private var last: CFTimeInterval = 0

        func start() {
            CADisplayLink(target: self, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            if last > 0, now - last > 0.25 { log("stall \(Int((now - last) * 1000)) ms") }
            last = now
        }
    }

    static func name(_ state: UIGestureRecognizer.State) -> String {
        switch state {
        case .possible: "possible"
        case .began: "began"
        case .changed: "changed"
        case .ended: "ended"
        case .cancelled: "cancelled"
        case .failed: "failed"
        @unknown default: "?"
        }
    }

    /// Sees every touch, recognizes nothing.
    final class Watcher: UIGestureRecognizer {
        private var seen: [ObjectIdentifier: UIGestureRecognizer.State] = [:]

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        private func note(_ phase: String, _ touches: Set<UITouch>) {
            guard let touch = touches.first else { return }
            let point = touch.location(in: nil)
            var line = "touch \(phase) \(Int(point.x)),\(Int(point.y))"
            if phase == "down" { line += " on \(touch.view.map { "\(type(of: $0))" } ?? "-") responder=\((touch.view as? UITextView)?.isFirstResponder == true)" }
            for g in touch.gestureRecognizers ?? [] where g !== self {
                let id = ObjectIdentifier(g)
                guard seen[id] != g.state else { continue }
                seen[id] = g.state
                if phase != "down" || g.state != .possible {
                    line += " | \(type(of: g))@\(g.view.map { "\(type(of: $0))" } ?? "-"):\(DayTrace.name(g.state))"
                }
            }
            DayTrace.log(line)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { seen = [:]; note("down", touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { note("move", touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { note("up", touches); state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { note("cancel", touches); state = .failed }
    }
}
