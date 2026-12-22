import SwiftUI
import XCTest
@testable import Kore_Native

/// [DEBUG-kb1] Throwaway: which fast changes of focus leave SwiftUI's count of
/// the keyboard's room wrong, and where the room has to be given up.
@MainActor
final class KeyboardProbeTests: XCTestCase {
    private final class Seen {
        var bar: CGFloat = 0
        var page: CGFloat = 0
        var pushed: CGFloat = -1
    }

    private struct Reader: View {
        let changed: (CGFloat) -> Void
        var body: some View {
            GeometryReader { page in
                Color.clear.onChange(of: page.safeAreaInsets.bottom, initial: true) { _, room in changed(room) }
            }
        }
    }

    private struct Room: ViewModifier {
        let keyboard: KeyboardWatch
        let on: Bool
        func body(content: Content) -> some View {
            content.ignoresSafeArea(on && !keyboard.visible ? .keyboard : [], edges: .bottom)
        }
    }

    private struct Screen: View {
        let keyboard: KeyboardWatch
        let seen: Seen
        let outer: Bool
        let inner: Bool
        @State private var path = [1]

        var body: some View {
            NavigationStack(path: $path) {
                Reader { seen.page = $0 }.modifier(Room(keyboard: keyboard, on: inner))
                    .navigationDestination(for: Int.self) { _ in
                        Reader { seen.pushed = $0 }.modifier(Room(keyboard: keyboard, on: inner))
                    }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 48)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { seen.bar = $0 }
            }
            .modifier(Room(keyboard: keyboard, on: outer))
        }
    }

    private var keyboard = KeyboardWatch()
    private var seen = Seen()
    private var window: UIWindow!
    private var field: UITextView!
    private var tokens: [NSObjectProtocol] = []
    private var events: [String] = []
    private var began = 0.0

    private func open(outer: Bool, inner: Bool) throws {
        close()
        keyboard = KeyboardWatch()
        seen = Seen()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Screen(keyboard: keyboard, seen: seen, outer: outer, inner: inner))
        window.makeKeyAndVisible()
        field = text()
        window.rootViewController!.view.addSubview(field)
        wait(0.5)
    }

    private func text() -> UITextView {
        let view = UITextView(frame: CGRect(x: 20, y: 200, width: 200, height: 40))
        view.inputAccessoryView = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 44))
        return view
    }

    private func close() {
        window?.endEditing(true)
        if window != nil { wait(1) }
        window?.isHidden = true
        window = nil
    }

    override func tearDown() async throws {
        close()
        tokens.forEach(NotificationCenter.default.removeObserver)
    }

    private func wait(_ seconds: Double) { EditorHarness.spin(seconds) }

    private func watch() {
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
                     UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                    let short = name.rawValue.replacingOccurrences(of: "UIKeyboard", with: "").replacingOccurrences(of: "Notification", with: "")
                    self.events.append(String(format: "%.2f %@ %.0f", CACurrentMediaTime() - self.began, short, 874 - end.minY))
                }
            })
        }
    }

    /// The runner's log keeps the lines that say "error:".
    private func say(_ what: String) {
        let guide = window.rootViewController!.view.keyboardLayoutGuide.layoutFrame.height
        let uikit = guide > 100 ? "UP" : "down"
        let room = seen.pushed > 100 ? "UP" : "down"
        print("[DEBUG-kb1] error: \(uikit == room ? "same" : "DIFFERENT") \(what) focus=\(field.isFirstResponder) watch=\(keyboard.visible) guide=\(guide) bar=\(seen.bar) root=\(seen.page) pushed=\(seen.pushed) | \(events.joined(separator: ", "))")
        events = []
        began = CACurrentMediaTime()
    }

    private func settle(_ what: String) { wait(1.2); say(what) }
    private func focus() { XCTAssertTrue(field.becomeFirstResponder()) }
    private func leave() { field.resignFirstResponder() }

    func testWhereTheRoomIsGivenUp() throws {
        watch()
        for (outer, inner) in [(false, false), (true, false), (false, true), (true, true)] {
            try open(outer: outer, inner: inner)
            focus(); settle("forced outer=\(outer) inner=\(inner) typing")
            keyboard.visible = false
            settle("forced outer=\(outer) inner=\(inner) watch says gone")
            keyboard.visible = true
            settle("forced outer=\(outer) inner=\(inner) watch says back")
        }
    }

    func testFastChangesOfFocus() throws {
        watch()
        try open(outer: false, inner: false)
        for gap in [0, 0.02, 0.05, 0.1, 0.2, 0.3, 0.4, 0.5] {
            focus(); wait(1); leave(); wait(gap); focus(); settle("refocus after \(gap)")
            leave(); settle("refocus after \(gap), then left")
            focus(); wait(gap); leave(); settle("left \(gap) after focus")
            focus(); wait(1); leave(); wait(0.05); focus(); wait(gap); leave(); settle("blink, left after \(gap)")
        }
    }

    func testOtherWays() throws {
        watch()
        try open(outer: false, inner: false)
        focus(); wait(1)
        UIView.performWithoutAnimation { leave() }
        settle("left without animation")
        focus(); wait(1)
        field.inputAccessoryView = nil; field.reloadInputViews(); leave()
        settle("accessory gone, left")
        field.inputAccessoryView = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 44))
        focus(); wait(1); leave(); wait(0.05); field.reloadInputViews()
        settle("left, inputs reloaded")
        focus(); wait(1); field.removeFromSuperview()
        settle("field removed while typing")
        window.rootViewController!.view.addSubview(field)
        focus(); wait(1)
        let other = text()
        window.rootViewController!.view.addSubview(other)
        other.becomeFirstResponder(); wait(0.05); other.removeFromSuperview()
        settle("moved to a field that goes")
        focus(); wait(1); field.isHidden = true
        settle("field hidden while typing")
        field.isHidden = false; leave(); settle("shown and left")
        for gap in [0, 0.1, 0.3] {
            focus(); wait(1)
            let sheet = UIHostingController(rootView: Color.red)
            leave(); wait(gap)
            window.rootViewController!.present(sheet, animated: true)
            settle("sheet \(gap) after leaving")
            sheet.dismiss(animated: true); settle("sheet closed")
            focus(); wait(1)
            window.rootViewController!.present(sheet, animated: true); wait(gap); leave()
            settle("left \(gap) after the sheet")
            sheet.dismiss(animated: true); wait(gap); leave()
            settle("that sheet closed, left again")
            leave(); wait(1)
        }
    }
}
