import AppKit
import SwiftUI

extension Notification.Name {
    /// The motion demo ticks the first open task on the Tasks page.
    static let koreDemoTick = Notification.Name("kore.mac.demoTick")
}

/// `-KoreMotionDemo`: walks the app's motion for a screen recording (CI
/// records it with `screencapture -v`): the nav disc and the tab pill
/// gliding, hovers fading, the palette settling with its selection gliding,
/// a task ticked. Never on in normal use.
@MainActor
enum MotionDemo {
    static func runIfAsked(_ session: MacSession) async {
        guard ProcessInfo.processInfo.arguments.contains("-KoreMotionDemo") else { return }
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Kore motion demo")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        setvbuf(stdout, nil, _IOLBF, 0)
        print("[kore-demo] launched")
        try? await Task.sleep(for: .seconds(1))
        NSApp.activate()
        var waited = 0
        while session.store?.loaded != true, waited < 30_000 { try? await Task.sleep(for: .milliseconds(50)); waited += 50 }
        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 300 }) else {
            print("[kore-demo] no window: \(NSApp.windows.map { "\($0.className) \($0.frame) visible=\($0.isVisible)" })")
            exit(1)
        }
        window.makeKeyAndOrderFront(nil)
        window.setFrame(window.screen?.visibleFrame ?? window.frame, display: true)
        let note = UserDefaults.standard.string(forKey: "KoreSnapshotNote")
        print("[kore-demo] start")
        await pause(2)

        // The sidebar's nav row: the selected disc glides button to button.
        for route in [MacRoute.allNotes, .tasks, .chat, .graph, .today] {
            session.go(route)
            await pause(1.1)
        }

        // Hover down the sidebar's rows: each tone fades in and out.
        let frame = window.frame
        for step in 0..<14 {
            move(to: CGPoint(x: frame.minX + 140, y: screenTop(window) + 150 + CGFloat(step) * 38))
            await pause(0.14)
        }
        move(to: CGPoint(x: frame.midX, y: screenTop(window) + 400))
        await pause(0.6)

        // Tabs: the front tab's pill glides to the tab brought forward.
        if let note { session.newTab(.note(note)) } else { session.newTab(.allNotes) }
        await pause(1.1)
        session.newTab(.tasks)
        await pause(1.1)
        for index in [0, 1, 2, 0, 2] {
            session.select(session.tabs[index].id)
            await pause(0.9)
        }
        session.close(session.tabs[2].id)
        await pause(0.9)
        session.close(session.tabs[1].id)
        await pause(1)

        // The palette settles in; typing filters; the selection glides.
        session.showsQuickOpen = true
        await pause(0.9)
        for character in "pro" {
            key(window, String(character))
            await pause(0.18)
        }
        await pause(0.8)
        for (code, character) in [(125, NSDownArrowFunctionKey), (125, NSDownArrowFunctionKey), (125, NSDownArrowFunctionKey), (126, NSUpArrowFunctionKey), (126, NSUpArrowFunctionKey)] {
            key(window, String(Character(UnicodeScalar(character)!)), code: UInt16(code))
            await pause(0.45)
        }
        await pause(0.5)
        session.showsQuickOpen = false
        await pause(1)

        // A task ticked: the disc fills, then the list closes up.
        session.go(.tasks)
        await pause(1.5)
        for _ in 0..<2 {
            NotificationCenter.default.post(name: .koreDemoTick, object: nil)
            await pause(2.2)
        }
        session.go(.today)
        await pause(1.5)
        print("[kore-demo] done")
        exit(0)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// The window's top edge in the global, top-left based coordinates CGEvent uses.
    private static func screenTop(_ window: NSWindow) -> CGFloat {
        let height = NSScreen.screens.first?.frame.height ?? window.frame.maxY
        return height - window.frame.maxY
    }

    /// A real mouse move (hover tracking follows the cursor), where allowed.
    private static func move(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private static func key(_ window: NSWindow, _ characters: String, code: UInt16 = 0) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: code == 0 ? [] : [.numericPad, .function],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }
}
