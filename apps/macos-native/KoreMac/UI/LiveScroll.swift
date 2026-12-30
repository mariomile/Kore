import AppKit

/// The scroll the person is moving. A page that slides under a pointer at
/// rest was hit-tested whole, several times a frame: AppKit for the cursor,
/// SwiftUI for its own hover, and every `PointerSense` a row brought under it.
/// On a page of cards that alone cost more than a frame. While a page
/// scrolls, the pointer is on what scrolls and on nothing in it; what it came
/// to rest on lights up once, at the end.
@MainActor final class LiveScroll: NSObject {
    static let shared = LiveScroll()
    /// Off until its cost is measured against the same build without it.
    static let key = "KoreLiveScrollHold"

    /// No scroll moved for this long: it is over. A mouse's wheel sends no
    /// end, and two fingers resting on the trackpad point at something again.
    private static let rest: TimeInterval = 0.15

    private weak var scroll: NSScrollView?
    private var moved: TimeInterval = 0
    private var ending = false
    /// Who the pointer went over meanwhile: read again when it ends.
    private let passed = NSHashTable<PointerSense.Sensor>.weakObjects()

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(moves(_:)), name: NSScrollView.didLiveScrollNotification, object: nil)
        center.addObserver(self, selector: #selector(ends(_:)), name: NSScrollView.didEndLiveScrollNotification, object: nil)
    }

    /// What answers for the pointer at `point` of the window over `page`, when
    /// that page is scrolling there. The note's text answers for itself: it
    /// has cards and a title of its own laid over it.
    func target(in page: NSView, at point: NSPoint) -> NSView? {
        guard let scroll, let shown = scroll.documentView, !(shown is MacNoteTextView), !Self.isPress(NSApp.currentEvent),
              scroll.isDescendant(of: page), scroll.bounds.contains(scroll.convert(point, from: nil)) else { return nil }
        return shown
    }

    /// Whether `sensor` waits for its page to stop; it is read again then.
    func holds(_ sensor: PointerSense.Sensor) -> Bool {
        guard let scroll, sensor.isDescendant(of: scroll) else { return false }
        passed.add(sensor)
        return true
    }

    /// A press, or what follows one, always reaches what is under it.
    private static func isPress(_ event: NSEvent?) -> Bool {
        switch event?.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged, .pressure: true
        default: false
        }
    }

    @objc private func moves(_ notification: Notification) {
        guard UserDefaults.standard.bool(forKey: Self.key), let now = notification.object as? NSScrollView else { return }
        if now !== scroll { end() }
        scroll = now
        moved = ProcessInfo.processInfo.systemUptime
        endSoon()
    }

    @objc private func ends(_ notification: Notification) {
        if notification.object as? NSScrollView === scroll { end() }
    }

    /// One wait at a time, which goes on for as long as the page moves.
    private func endSoon() {
        guard !ending else { return }
        ending = true
        Task {
            var left = Self.rest
            while left > 0 {
                try? await Task.sleep(for: .seconds(left))
                left = moved + Self.rest - ProcessInfo.processInfo.systemUptime
            }
            ending = false
            end()
        }
    }

    private func end() {
        guard let window = scroll?.window else { return scroll = nil }
        scroll = nil
        let sensors = passed.allObjects
        passed.removeAllObjects()
        for sensor in sensors { sensor.lookAgain() }
        // AppKit's cursor and SwiftUI's own hover look again at a move: one to where the pointer is.
        let place = window.mouseLocationOutsideOfEventStream
        guard NSApp.isActive, window.contentView?.frame.contains(place) == true,
              let move = NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: NSEvent.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        window.postEvent(move, atStart: false)
    }
}
