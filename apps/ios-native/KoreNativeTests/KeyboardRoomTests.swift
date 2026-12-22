import SwiftUI
import XCTest
@testable import Kore_Native

/// The room under a page and the tab bar follow the same word on whether the
/// keyboard is up, whatever SwiftUI still keeps for it.
@MainActor
final class KeyboardRoomTests: XCTestCase {
    /// Where the bar ends, and the room each page of the stack keeps under itself.
    private final class Seen {
        var bar: CGFloat = 0
        var root: CGFloat = 0
        var pushed: CGFloat = 0
    }

    private struct Page: View {
        let room: (CGFloat) -> Void

        var body: some View {
            GeometryReader { page in
                Color.clear.onChange(of: page.safeAreaInsets.bottom, initial: true) { _, bottom in room(bottom) }
            }
            .pageSurface()
        }
    }

    private struct Screen: View {
        let keyboard: KeyboardWatch
        let seen: Seen
        @State var path: [Int]

        var body: some View {
            NavigationStack(path: $path) {
                Page { seen.root = $0 }
                    .navigationDestination(for: Int.self) { _ in Page { seen.pushed = $0 } }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 48)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { seen.bar = $0 }
            }
            .keyboardRoom(keyboard)
        }
    }

    private let keyboard = KeyboardWatch()
    private let seen = Seen()
    private let field = UITextField()
    private var window: UIWindow!

    private func open(path: [Int]) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Screen(keyboard: keyboard, seen: seen, path: path))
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
        XCTAssertTrue(done(), "\(what): bar ends at \(seen.bar), the pages keep \(seen.root) and \(seen.pushed)")
    }

    /// SwiftUI still holds the keyboard's room while the watch says it is
    /// gone: what a phone showed as a tab bar in the middle of the screen.
    func testNoRoomIsKeptForAKeyboardThatIsGone() throws {
        try open(path: [])
        assertTheRoomGoes { seen.root }
    }

    func testAPushedPageGivesTheRoomUpToo() throws {
        try open(path: [1])
        assertTheRoomGoes { seen.pushed }
    }

    private func assertTheRoomGoes(under page: () -> CGFloat) {
        let bottom = window.bounds.maxY
        XCTAssertTrue(field.becomeFirstResponder())
        wait("the keyboard makes room") { keyboard.visible && seen.bar < bottom - 200 && page() > 200 }
        keyboard.visible = false
        wait("the room goes with it") { seen.bar > bottom - 60 && page() < 200 }
        XCTAssertTrue(field.isFirstResponder, "the keyboard itself is still up")
    }
}
