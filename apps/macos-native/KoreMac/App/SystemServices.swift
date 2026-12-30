import AppKit
import CoreSpotlight

/// The Mac's own ways into Kore, which a web view can't offer.
///
/// Services: select text in any app, then app menu > Services > "Add to Kore
/// Today" (or right-click > Services) and it lands in today's note.
final class KoreServices: NSObject {
    @objc func addToToday(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        Task { @MainActor in
            // One line per paragraph the selection held.
            for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                await QuickEntry.add(line, asTask: false)
            }
        }
    }
}

/// Handoff between the Mac and the iPhone: the open note travels as its
/// vault-relative path (both read the same vault through Kore Cloud).
enum Handoff {
    static let noteType = "app.kore.note"
}

/// Spotlight: a click on a note in ⌘Space results opens it here. Handoff
/// from the iPhone lands here too.
enum SpotlightOpen {
    @MainActor
    static func handle(_ activity: NSUserActivity) -> Bool {
        if activity.activityType == Handoff.noteType,
           let path = activity.userInfo?["path"] as? String, let session = MacSession.current {
            session.go(.note(path))
            NSApp.activate()
            return true
        }
        guard activity.activityType == CSSearchableItemActionType,
              let path = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let session = MacSession.current else { return false }
        session.go(.note(path))
        NSApp.activate()
        return true
    }
}

/// Two fingers across the trackpad go back and forward, as in Safari and
/// Finder (System Settings > Trackpad > "Swipe between pages"). The page it
/// leads to is live under the fingers (`SwipeStage`), and the route changes
/// as the system's settle lands on it. Pages that scroll sideways themselves
/// (canvas, graph, tables) and a wide board inside a note keep the
/// gesture for their own scrolling.
@MainActor
enum SwipeNavigation {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            track(event)
            return event
        }
        if ProcessInfo.processInfo.arguments.contains("-KoreSwipeKeys") { installRehearsal() }
    }

    /// `-KoreSwipeKeys` (end-to-end flows, which cannot move two fingers):
    /// ⌃⌥⌘[ carries the page half way back and holds it there, again lands
    /// the swipe; ⌃⌥⌘] lets a held swipe go back.
    private static var rehearsal: Any?
    private static func installRehearsal() {
        rehearsal = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .option, .control],
                  let key = event.charactersIgnoringModifiers, key == "[" || key == "]",
                  let session = MacSession.current, let stage = SwipeStage.shared else { return event }
            if key == "]" {
                if stage.isSwiping { stage.end(landed: false) {} }
            } else if stage.isSwiping {
                stage.end(landed: true) { session.tabs.goBack() }
            } else if session.tabs.canGoBack, stage.begin(back: true) {
                stage.move(0.5)
            }
            return nil
        }
    }

    private static func track(_ event: NSEvent) {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5,
              let session = MacSession.current, swipes(on: session.route), !onSidewaysScroller(event.locationInWindow, in: event.window) else { return }
        let back = event.scrollingDeltaX > 0
        guard back ? session.tabs.canGoBack : session.tabs.canGoForward else { return }
        let go = { if back { session.tabs.goBack() } else { session.tabs.goForward() } }
        // The page it leads to rides under the fingers (`SwipeStage`); with
        // Reduce Motion, or no page to show, the swipe just goes there.
        let stage = MacTokens.reduceMotion ? nil : SwipeStage.shared
        let live = stage?.begin(back: back) == true
        var landed = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: back ? 0 : -1,
                              max: back ? 1 : 0) { amount, phase, complete, _ in
            MainActor.assumeIsolated {
                guard live, let stage else {
                    // .ended means the swipe crossed the line (.cancelled snaps back):
                    // go now, before the system's settle finishes.
                    if phase == .ended, !landed { landed = true; go() }
                    return
                }
                stage.move(abs(amount))
                if phase == .ended { landed = true }
                if phase == .cancelled { landed = false }
                // The system settles the page the rest of the way, then the route follows.
                if complete { stage.end(landed: landed, go: go) }
            }
        }
    }

    /// Whether `point` (the window's) is on something wider than its room, as
    /// a board in the note, at its first lane too.
    static func onSidewaysScroller(_ point: NSPoint, in window: NSWindow?) -> Bool {
        guard let window, let content = window.contentView else { return false }
        if TableWheel.table(at: point, in: window) != nil { return true }
        var node = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let view = node {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.frame.width > scroll.contentView.bounds.width + 1 { return true }
            node = view.superview
        }
        return false
    }

    private static func swipes(on route: MacRoute) -> Bool {
        switch route {
        case .outside(let path): OutsideFile.kind(of: (path as NSString).pathExtension) != .canvas
        case .canvas, .graph, .graphPart, .localGraph, .type, .base, .folder, .allNotes, .tag: false
        default: true
        }
    }
}
