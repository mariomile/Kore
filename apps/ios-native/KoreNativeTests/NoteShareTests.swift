import UIKit
import XCTest
@testable import Kore_Native

/// The share sheet, asked for from a menu.
@MainActor final class NoteShareTests: XCTestCase {
    /// A file ready while the menu it was picked from still closes: the sheet
    /// is not lost with the menu, however far that is.
    func testTheSheetOutlivesTheMenuItWasPickedFrom() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), before = scene.keyWindow, root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.windowScene = nil
            before?.makeKeyAndVisible()
        }
        let file = try SentFile.write(Data("Words".utf8), named: "Test.txt")
        defer { SentFile.remove(file) }

        for wait in [0, 60, 120, 200, 300, 450, 700] {
            let button = MenuButton(frame: CGRect(x: 40, y: 120, width: 80, height: 44))
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(children: [UIAction(title: "Share") { _ in }])
            root.view.addSubview(button)
            button.performPrimaryAction()
            let isUp = await becomes { button.isMenuUp }
            XCTAssertTrue(isUp, "the menu opens")
            try await Task.sleep(for: .milliseconds(700))
            button.contextMenuInteraction?.dismissMenu()
            try await Task.sleep(for: .milliseconds(wait))
            print("[kore-native] share after \(wait) ms over \(screens(root))")
            NoteShare.show([file])
            let isThere = await becomes { Self.sheet(over: root)?.view.window != nil }
            // Long enough for the menu to be gone, and all that goes with it.
            try await Task.sleep(for: .seconds(1))
            XCTAssertTrue(isThere && Self.sheet(over: root)?.view.window != nil, "\(wait) ms after the menu began to close")
            root.dismiss(animated: false)
            let isGone = await becomes { root.presentedViewController == nil }
            XCTAssertTrue(isGone)
            button.removeFromSuperview()
        }
    }

    private static func sheet(over root: UIViewController) -> UIViewController? {
        var top = root.presentedViewController
        while let next = top, !(next is UIActivityViewController) { top = next.presentedViewController }
        return top
    }

    private func screens(_ root: UIViewController) -> String {
        var words: [String] = [], top: UIViewController? = root
        while let screen = top {
            words.append("\(type(of: screen)) closing \(screen.isBeingDismissed) moving \(screen.transitionCoordinator != nil)")
            top = screen.presentedViewController
        }
        return words.joined(separator: " > ")
    }

    private func becomes(within seconds: TimeInterval = 10, _ isSo: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isSo(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        return isSo()
    }
}

private final class MenuButton: UIButton {
    private(set) var isMenuUp = false

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        isMenuUp = true
    }
}
