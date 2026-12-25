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
/// Finder (System Settings > Trackpad > "Swipe between pages"). The page
/// changes the moment the swipe completes: nothing waits for an animation.
/// Pages that scroll sideways themselves (canvas, graph, tables) keep the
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
    }

    private static func track(_ event: NSEvent) {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5,
              let session = MacSession.current, swipes(on: session.route) else { return }
        let back = event.scrollingDeltaX > 0
        guard back ? session.canGoBack : session.canGoForward else { return }
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: back ? 0 : -1,
                              max: back ? 1 : 0) { _, phase, _, _ in
            // .ended means the swipe crossed the line (.cancelled snaps back):
            // go now, before the system's settle finishes.
            guard phase == .ended, !done else { return }
            done = true
            if back { session.goBack() } else { session.goForward() }
        }
    }

    private static func swipes(on route: MacRoute) -> Bool {
        switch route {
        case .canvas, .graph, .localGraph, .type, .base, .folder, .allNotes, .tag: false
        default: true
        }
    }
}
