import AppKit
import SwiftUI
import XCTest

/// Does a page's `.onHover` hear the pointer? Each page is a hosting view of
/// its own inside the window's (MainWindow's PaneArea).
@MainActor final class HoverProbeTests: XCTestCase {
    private struct Page: View {
        let name: String
        let heard: (String) -> Void
        var body: some View {
            Color.gray.contentShape(Rectangle()).onHover { heard("\(name) \($0)") }
        }
    }

    private struct Nested: NSViewRepresentable {
        let made: (NSView) -> Void
        let heard: (String) -> Void
        func makeNSView(context: Context) -> NSView {
            let box = NSView()
            let view = NSHostingView(rootView: Page(name: "page", heard: heard))
            view.sizingOptions = []
            view.safeAreaRegions = []
            view.autoresizingMask = [.width, .height]
            box.addSubview(view)
            made(view)
            return box
        }
        func updateNSView(_ box: NSView, context: Context) {}
    }

    func testAPageHearsThePointer() async throws {
        var heard: [String] = [], inner: NSView?
        let root = NSHostingView(rootView: HStack(spacing: 0) {
            Page(name: "side") { heard.append($0) }
            Nested(made: { inner = $0 }, heard: { heard.append($0) })
        }.frame(width: 400, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(1))
        func say(_ view: NSView?, _ name: String) {
            for area in view?.trackingAreas ?? [] { print("[hover] Executed: \(name) \(view?.frame ?? .zero) area \(area.rect) options \(area.options.rawValue) owner \(type(of: area.owner as Any))") }
        }
        say(root, "root")
        say(inner, "inner")
        func move(_ x: CGFloat, to view: NSView?, _ how: String) async throws {
            heard = []
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: x, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            view?.mouseMoved(with: event)
            try await Task.sleep(for: .milliseconds(300))
            print("[hover] Executed: \(how) at \(x): \(heard)")
        }
        try await move(100, to: root, "root.mouseMoved")
        try await move(300, to: root, "root.mouseMoved")
        try await move(300, to: inner, "inner.mouseMoved")
        try await move(100, to: inner, "inner.mouseMoved")
        // The real pointer, as a person's hand moves it.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for x in [60, 100, 260, 300, 304] as [CGFloat] {
            heard = []
            CGWarpMouseCursorPosition(CGPoint(x: 200 + x, y: top - 400))
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 200 + x, y: top - 400), mouseButton: .left)?.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(500))
            print("[hover] Executed: pointer at \(x), key \(window.isKeyWindow): \(heard)")
        }
    }
}
