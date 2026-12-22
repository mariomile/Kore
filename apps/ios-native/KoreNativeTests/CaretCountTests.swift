import XCTest
@testable import Kore_Native

/// [DEBUG-2cur] What draws a caret in the note, step by step.
@MainActor
final class CaretCountTests: XCTestCase {
    private func carets(in root: UIView) -> [UIView] {
        root.subviews.flatMap { sub in
            (String(describing: type(of: sub)).range(of: "cursor|caret", options: [.regularExpression, .caseInsensitive]) != nil ? [sub] : []) + carets(in: sub)
        }
    }

    private func interactions(in root: UIView) -> [UITextSelectionDisplayInteraction] {
        root.interactions.compactMap { $0 as? UITextSelectionDisplayInteraction } + root.subviews.flatMap { interactions(in: $0) }
    }

    /// Not masked out, not hidden, up to the window.
    private func shows(_ view: UIView) -> Bool {
        if let mask = view.layer.mask, mask.frame.isEmpty { return false }
        var node: UIView? = view
        while let here = node { if here.isHidden || here.alpha < 0.01 { return false }; if here is UIWindow { return true }; node = here.superview }
        return false
    }

    private func dump(_ step: String, _ h: EditorHarness) {
        let id = { (v: AnyObject?) in v.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue) & 0xFFFFF, radix: 16) } ?? "nil" }
        print("[DEBUG-2cur] == \(step) sel=\(h.view.selectedRange) first=\(h.view.isFirstResponder)")
        for v in carets(in: h.window) {
            print("[DEBUG-2cur]   \(type(of: v)) \(id(v)) in \(v.superview.map { "\(type(of: $0)) \(id($0))" } ?? "-") frame=\(v.convert(v.bounds, to: h.view)) hidden=\(v.isHidden) alpha=\(v.alpha) mask=\(v.layer.mask != nil) shows=\(shows(v))")
        }
        for i in interactions(in: h.window) {
            print("[DEBUG-2cur]   interaction \(id(i)) on \(i.view.map { "\(type(of: $0))" } ?? "-") active=\(i.isActivated) cursor=\(type(of: i.cursorView)) \(id(i.cursorView)) inWindow=\(i.cursorView.window != nil)")
        }
    }

    func testWhatDrawsACaret() {
        let h = EditorHarness("- one two three\n- |\n\n\n")
        defer { h.tearDown() }
        h.view.useSmoothCaret(true)
        let step = { (name: String, act: () -> Void) in act(); EditorHarness.spin(0.6); self.dump(name, h) }
        step("open") {}
        step("end of note") { h.caret((h.text as NSString).length) }
        step("empty bullet") { h.caret(18) }
        step("typed") { h.type("abc") }
        step("backspace") { h.backspace(3) }
        step("return") { h.ret() }
        step("undo") { h.undo() }
        step("range") { h.select(NSRange(location: 2, length: 5)) }
        step("caret again") { h.caret(18) }
        step("resign") { _ = h.view.resignFirstResponder() }
        step("focus again") { _ = h.view.becomeFirstResponder() }
        step("caret moved after refocus") { h.caret((h.text as NSString).length) }
        step("app inactive") {
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
        }
        step("app active") {
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        }
        step("not editable") { h.view.isEditable = false }
        step("editable, focus") { h.view.isEditable = true; _ = h.view.becomeFirstResponder(); h.caret(18) }
        step("out of the window") { let up = h.view.superview!; h.view.removeFromSuperview(); up.addSubview(h.view) }
        step("back, focus") { _ = h.view.becomeFirstResponder(); h.caret(18) }
        step("dark") { h.window.overrideUserInterfaceStyle = .dark }
        step("tint clear and back") { let t = h.view.tintColor; h.view.tintColor = .clear; EditorHarness.spin(0.1); h.view.tintColor = t }
        step("reload from disk") { h.diskChange("- one two three\n- \n\n\nmore\n") }
        step("caret after reload") { h.caret(18) }
        step("floating cursor") {
            h.view.beginFloatingCursor(at: CGPoint(x: 60, y: 60)); EditorHarness.spin(0.3)
            h.view.updateFloatingCursor(at: CGPoint(x: 60, y: 120)); EditorHarness.spin(0.3)
            self.dump("floating cursor, held", h)
            h.view.endFloatingCursor()
        }
        step("placeholder/marked text") { h.view.setMarkedText("ab", selectedRange: NSRange(location: 2, length: 0)) }
        step("unmark") { h.view.unmarkText() }
        step("other window key") {
            let other = UIWindow(frame: h.window.frame); other.rootViewController = UIViewController(); other.makeKeyAndVisible()
            EditorHarness.spin(0.4); self.dump("other window key, held", h)
            other.isHidden = true; h.window.makeKeyAndVisible()
        }
        step("focus at the end") { _ = h.view.becomeFirstResponder(); h.caret((h.text as NSString).length) }
    }
}
