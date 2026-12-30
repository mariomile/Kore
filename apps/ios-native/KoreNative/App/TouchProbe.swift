import SwiftUI
import UIKit

/// Temporary: writes where each finger lands, to find a lost tap. Not for a release.
@MainActor enum TouchProbe {
    static let file = UserDefaults.standard.string(forKey: "KoreTouchProbe")
    static let still = UserDefaults.standard.bool(forKey: "KoreTouchProbeStill")
    static let cure = UserDefaults.standard.integer(forKey: "KoreTouchProbeCure")
    private static let begin = CACurrentMediaTime()

    static func note(_ line: @autoclosure () -> String) {
        guard let file else { return }
        let text = String(format: "%.3f ", CACurrentMediaTime() - begin) + line() + "\n"
        guard let out = fopen(file, "a") else { return }
        fputs(text, out)
        fclose(out)
    }

    /// What UIKit has on screen, some time after the ask.
    static func watch() {
        guard file != nil else { return }
        for delay in [0.15, 0.4, 0.8, 1.5, 3.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { note("after \(delay): " + state()) }
        }
    }

    static func state() -> String {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, let root = window.rootViewController else { return "no window" }
        var stacks: [String] = [], editors: [String] = []
        func controllers(_ controller: UIViewController) {
            if let nav = controller as? UINavigationController {
                let moving = nav.transitionCoordinator.map { " moving cancelled \($0.isCancelled) interactive \($0.isInteractive)" } ?? ""
                stacks.append("\(nav.viewControllers.count)\(moving) top in window \(nav.topViewController?.viewIfLoaded?.window != nil)")
            }
            controller.children.forEach(controllers)
        }
        func texts(_ view: UIView) {
            if let text = view as? NoteTextView { editors.append("\(text.textStorage.length)\(text.isFirstResponder ? "F" : "")") }
            view.subviews.forEach(texts)
        }
        controllers(root)
        texts(window)
        return "stacks \(stacks) editors \(editors) key \(window.isKeyWindow)"
    }

    static let ask = Notification.Name("koreProbeNewNote")

    /// Opens Notes, then a new note, at every distance from the change of tab, with no finger and no test looking.
    static func sweep(_ tabs: OpenTabs) async {
        guard UserDefaults.standard.bool(forKey: "KoreTouchProbeSweep") else { return }
        try? await Task.sleep(for: .seconds(2))
        for round in 0..<76 {
            let delay = (round % 19) * 50
            withAnimation(.koreSnappy) { tabs.tab = .all }
            try? await Task.sleep(for: .milliseconds(delay))
            NotificationCenter.default.post(name: ask, object: nil)
            try? await Task.sleep(for: .seconds(2.2))
            note("sweep \(round) delay \(delay) open \(tabs.all.count): \(state())")
            tabs.all = NavigationPath()
            try? await Task.sleep(for: .seconds(0.9))
            withAnimation(.koreSnappy) { tabs.tab = .daily }
            try? await Task.sleep(for: .seconds(0.9))
        }
        note("sweep over")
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
