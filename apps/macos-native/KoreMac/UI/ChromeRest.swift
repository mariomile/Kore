import AppKit
import SwiftUI

/// The window steps back while a note is written, in Focus mode or where
/// Settings asks for it: the sidebar, the strip over
/// the page, the page's buttons and the traffic lights fade away after a few letters, and come
/// back with the pointer, a shortcut or the keys leaving the note. Opacity
/// alone changes, so nothing is laid out again and the page never moves.
///
/// In Focus mode moving the pointer over the page is not enough: only
/// reaching for what faded brings it back.
@MainActor @Observable
final class ChromeRest {
    static let shared = ChromeRest()

    /// Whether a few letters fade the window outside Focus mode too (Settings > Writing), off unless turned on.
    nonisolated static let key = "kore.mac.hidesWindowWhileWriting"
    /// Nearly gone: at nothing at all VoiceOver and the pointer lose the buttons.
    static let faded = 0.001

    private(set) var resting = false

    /// So many letters within so long are writing, not a correction.
    private static let burst: (letters: Int, time: TimeInterval) = (3, 1.5)
    /// How far the pointer goes before it means it: over the page, and where something faded.
    private static let travel: (page: CGFloat, edge: CGFloat) = (24, 4)

    @ObservationIgnored private var letters: [TimeInterval] = []
    @ObservationIgnored private var travelled: CGFloat = 0
    @ObservationIgnored private let pieces = NSHashTable<NSView>.weakObjects()
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var watcher: NSObjectProtocol?

    /// What may fade right now, read at the letter that would do it.
    @ObservationIgnored var allowed: () -> Bool = {
        !NSWorkspace.shared.isVoiceOverEnabled && (MacAppearance.focusMode || UserDefaults.standard.bool(forKey: key))
    }

    /// Whether a pane's buttons fade: only on the window's top row, where the
    /// pointer's way back is (`isOnEdge`).
    static func fades(_ pane: MacPane.ID, in tab: MacTab) -> Bool { tab.tree.neighbour(of: pane, toward: .top) == nil }

    /// A piece of the window that fades with the rest.
    func add(_ piece: NSView) { pieces.add(piece) }

    /// A piece that comes into a window already resting (the sidebar rebuilt
    /// by a change of look) starts faded, as the others are.
    func settle(_ piece: NSView) {
        if resting, piece.window.map(CloseKey.holdsTabs) == true { piece.alphaValue = Self.faded }
    }

    // MARK: Writing

    /// A key changed a note's text. Every letter comes through here: it is
    /// two comparisons until the window has something to do.
    func typed(at time: TimeInterval, in window: NSWindow?) {
        // A note's own window has nothing to hide, and its letters are not the main window's.
        guard window.map(CloseKey.holdsTabs) ?? true else { return }
        travelled = 0
        guard !resting else { return }
        letters.append(time)
        if letters.count > Self.burst.letters { letters.removeFirst() }
        guard letters.count == Self.burst.letters, time - letters[0] <= Self.burst.time, allowed() else { return }
        rest(window)
    }

    private func rest(_ window: NSWindow?) {
        self.window = window
        resting = true
        fade()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.heard(event) }
            return event
        }
        watcher = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
    }

    // MARK: Coming back

    /// `leaving` is the window whose note lost the keys: a note's own window
    /// takes nothing from the main window's count.
    func wake(leaving window: NSWindow? = nil) {
        guard window.map(CloseKey.holdsTabs) ?? true else { return }
        letters = []
        travelled = 0
        guard resting else { return }
        resting = false
        fade()
        monitor.map(NSEvent.removeMonitor)
        watcher.map(NotificationCenter.default.removeObserver)
        (monitor, watcher) = (nil, nil)
    }

    private func heard(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            // A shortcut reaches for the window; Escape asks for it back.
            if !event.modifierFlags.isDisjoint(with: [.command, .control]) || event.keyCode == 53 { wake() }
        case .mouseMoved:
            pointerMoved(by: hypot(event.deltaX, event.deltaY), onEdge: isOnEdge(event))
        default:
            if isOnEdge(event) { wake() }
        }
    }

    func pointerMoved(by distance: CGFloat, onEdge: Bool) {
        travelled += distance
        if onEdge ? travelled > Self.travel.edge : travelled > Self.travel.page && !MacAppearance.focusMode { wake() }
    }

    /// Over the sidebar's column, the title bar's line or the page's buttons under it, where things faded.
    private func isOnEdge(_ event: NSEvent) -> Bool {
        guard let window = event.window, CloseKey.holdsTabs(window), let height = window.contentView?.bounds.height else { return false }
        let place = event.locationInWindow
        return place.x < MacSession.current?.sideColumn ?? 0 || place.y > height - MacTokens.titleBar - MacTokens.pageBar
    }

    /// On layers the render server fades, turning around from where they are.
    /// Every main window rests as one: they share the tabs and the buttons'
    /// state, so one left in view would show what the others hide.
    private func fade() {
        let shown = resting ? Self.faded : 1
        var pieces = pieces.allObjects.filter { $0.window.map(CloseKey.holdsTabs) == true }
        for window in NSApplication.shared.windows where CloseKey.holdsTabs(window) && !window.styleMask.contains(.fullScreen) {
            pieces += [.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = KoreTokensGen.Motion.fade
            for piece in pieces { piece.animator().alphaValue = shown }
        }
    }
}

extension View {
    /// Fades with the window's other buttons while a note is written; `rests`
    /// false for what the pointer has no way back to when it fades.
    func restsWhileWriting(_ rests: Bool = true) -> some View { modifier(RestsWhileWriting(rests: rests)) }
}

private struct RestsWhileWriting: ViewModifier {
    let rests: Bool

    func body(content: Content) -> some View {
        let resting = rests && ChromeRest.shared.resting
        content
            .opacity(resting ? ChromeRest.faded : 1)
            .animation(MacTokens.fade, value: resting)
    }
}
