import SwiftUI
import XCTest
@testable import Kore_Native

/// The room under a page and the tab bar follow the same word on whether the
/// keyboard is up, whatever SwiftUI still keeps for it.
@MainActor
final class KeyboardRoomTests: XCTestCase {
    /// Where the bar ends and how much room the page keeps under itself.
    private final class Seen {
        var bar: CGFloat = 0
        var page: CGFloat = 0
    }

    private struct Screen: View {
        let keyboard: KeyboardWatch
        let seen: Seen

        var body: some View {
            NavigationStack {
                GeometryReader { page in
                    Color.clear.onChange(of: page.safeAreaInsets.bottom, initial: true) { _, room in seen.page = room }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 48)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { seen.bar = $0 }
            }
            .modifier(Room(keyboard: keyboard, on: !Self.off))
        }

        // [DEBUG-kb1] the same screen without the fix
        nonisolated(unsafe) static var off = false
        struct Room: ViewModifier {
            let keyboard: KeyboardWatch
            let on: Bool
            func body(content: Content) -> some View {
                if on { content.keyboardRoom(keyboard) } else { content }
            }
        }
    }

    private let keyboard = KeyboardWatch()
    private let seen = Seen()
    private let field = UITextField()
    private var window: UIWindow!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Screen(keyboard: keyboard, seen: seen))
        window.makeKeyAndVisible()
        window.rootViewController?.view.addSubview(field)
    }

    override func tearDown() async throws {
        field.resignFirstResponder()
        window.isHidden = true
    }

    private func wait(_ what: String, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertTrue(done(), "\(what): bar ends at \(seen.bar), page keeps \(seen.page)")
    }

    /// SwiftUI still holds the keyboard's room while the watch says it is
    /// gone: what a phone showed as a tab bar in the middle of the screen.
    func testNoRoomIsKeptForAKeyboardThatIsGone() {
        let bottom = window.bounds.maxY
        XCTAssertTrue(field.becomeFirstResponder())
        wait("the keyboard makes room") { keyboard.visible && seen.bar < bottom - 200 && seen.page > 200 }
        keyboard.visible = false
        wait("the room goes with it") { seen.bar > bottom - 60 && seen.page < 200 }
    }

    /// Text tapped again while the keyboard is still going down.
    func testAKeyboardCalledBackAsItLeavesIsUp() {
        XCTAssertTrue(field.becomeFirstResponder())
        wait("the keyboard is up") { keyboard.visible && seen.page > 200 }
        field.resignFirstResponder()
        EditorHarness.spin(0.1)
        XCTAssertTrue(field.becomeFirstResponder())
        EditorHarness.spin(1.5)
        XCTAssertTrue(keyboard.visible)
        XCTAssertGreaterThan(seen.page, 200)
    }

    // [DEBUG-kb1] must fail: proves the test sees the bug.
    func testDebugWithoutTheFix() {
        Screen.off = true
        defer { Screen.off = false }
        window.rootViewController = UIHostingController(rootView: Screen(keyboard: keyboard, seen: seen))
        window.rootViewController?.view.addSubview(field)
        window.layoutIfNeeded()
        testNoRoomIsKeptForAKeyboardThatIsGone()
    }
}
