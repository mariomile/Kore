import SwiftUI
import UIKit

/// Temporary: writes where each finger lands, to find a lost tap. Not for a release.
@MainActor enum TouchProbe {
    static let file = UserDefaults.standard.string(forKey: "KoreTouchProbe")
    static let still = UserDefaults.standard.bool(forKey: "KoreTouchProbeStill")
    private static let begin = CACurrentMediaTime()

    static func note(_ line: @autoclosure () -> String) {
        guard let file else { return }
        let text = String(format: "%.3f ", CACurrentMediaTime() - begin) + line() + "\n"
        if let handle = FileHandle(forWritingAtPath: file) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: URL(fileURLWithPath: file))
        }
    }

    static func start() {
        guard file != nil,
              let from = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let to = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.probeSend(_:))) else { return }
        method_exchangeImplementations(from, to)
        note("start still=\(still)")
    }
}

extension UIWindow {
    @objc func probeSend(_ event: UIEvent) {
        for touch in event.allTouches ?? [] where touch.phase != .stationary && touch.phase != .moved {
            var faintest: CGFloat = 1
            var stack = ""
            var view = touch.view
            while let node = view {
                faintest = min(faintest, node.alpha)
                if let controller = node.next as? UINavigationController { stack += " nav\(controller.viewControllers.count)a\(node.alpha)" }
                view = node.superview
            }
            let point = touch.location(in: nil)
            let late = CACurrentMediaTime() - touch.timestamp
            let kind = touch.view.map { String(String(describing: type(of: $0)).prefix(50)) } ?? "nil"
            TouchProbe.note("touch \(touch.phase.rawValue) at \(Int(point.x)),\(Int(point.y)) late \(Int(late * 1000))ms on \(kind) alpha \(faintest)\(stack)")
        }
        probeSend(event)
    }
}
