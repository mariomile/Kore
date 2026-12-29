import AppKit
import SwiftUI
import XCTest

/// A window that takes real keys in a unit test, through the app's own queue.
@MainActor enum LiveWindow {
    /// Says it is the key window also on a Mac that gives a test none, for
    /// what only shows there. It gets no real keys for it.
    private final class AlwaysKey: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    static func make(_ content: some View, size: NSSize, isAlwaysKey: Bool = false, in test: XCTestCase) -> NSWindow {
        let frame = NSRect(origin: NSPoint(x: 80, y: 200), size: size)
        let window = isAlwaysKey ? AlwaysKey(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            : NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        test.addTeardownBlock { @MainActor in window.close() }
        return window
    }

    /// Lets the app run: its events, its queue, and what is posted here.
    /// Returns each change in who holds the keyboard.
    @discardableResult static func live(_ seconds: Double) async throws -> [String] {
        var story: [String] = [], last = ""
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            let now = "\(name(NSApp.keyWindow)) > \(name(NSApp.keyWindow?.firstResponder))"
            if now != last { story.append("\(Int(Date().timeIntervalSince(start) * 1000)) ms \(now)") }
            last = now
            try await Task.sleep(for: .milliseconds(15))
        }
        return story
    }

    static func name(_ thing: Any?) -> String { thing.map { String(describing: Swift.type(of: $0)) } ?? "none" }

    /// Posts a click at `point` of `view`.
    static func click(_ view: NSView, at point: NSPoint) throws {
        let window = try XCTUnwrap(view.window), place = view.convert(point, to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            NSApp.postEvent(try XCTUnwrap(event), atStart: false)
        }
    }

    static let left = "\u{F702}", right = "\u{F703}", down = "\u{F701}", escape = "\u{1b}"
    private static let codes: [Character: UInt16] = ["m": 46, "o": 31, "r": 15, "\r": 36, "\u{1b}": 53, "\u{F702}": 123, "\u{F703}": 124, "\u{F701}": 125, "\u{7f}": 51, " ": 49, "x": 7, "b": 11, "k": 40,
                                                    "\t": 48, "1": 18, "2": 19, ".": 47, "/": 44, "[": 33, "]": 30]

    /// Posts `keys` to `window`, or where the system would send them: to the key window.
    static func type(_ keys: String, in window: NSWindow? = nil, held: Bool = false) throws {
        for event in try events(keys, in: XCTUnwrap(window ?? NSApp.keyWindow), held: held) { NSApp.postEvent(event, atStart: false) }
    }

    /// `keys` as pressed and let go in `window`; `held`, as the repeats of a key kept down.
    static func events(_ keys: String, in window: NSWindow, held: Bool = false) throws -> [NSEvent] {
        try keys.flatMap { key in
            try [NSEvent.EventType.keyDown, .keyUp].map { kind in
                try XCTUnwrap(NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: String(key),
                                               charactersIgnoringModifiers: String(key), isARepeat: held && kind == .keyDown, keyCode: codes[key] ?? 0))
            }
        }
    }
}
