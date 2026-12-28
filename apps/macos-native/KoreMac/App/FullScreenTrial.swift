import AppKit
import SwiftUI

/// TRIAL ONLY, never merged: what may make a full-screen window slow on a
/// 120 Hz screen, each part with a switch. Opened by hand, every part is on.
/// `-KoreTrialRun <file>` scrolls the long note by itself, in a window and in
/// full screen, one part at a time, and writes when each stretch began and
/// ended, to be read against the window server's own frames.
@MainActor @Observable
final class FullScreenTrial {
    static let shared = FullScreenTrial()

    enum Part: String, CaseIterable {
        /// No caret with an endless animation, neither Kore's nor AppKit's.
        case caret
        /// The frame meter asks for no fixed 120 Hz.
        case pace
        /// Nothing blurred, no glass, no shadow over the page.
        case glass
        /// The three things in `glass`, each alone: what is blurred behind the
        /// window, the shadow of the page, the glass of tabs and buttons.
        case blur, lift, tabs
        /// Marks of agents at work stand still.
        case marks
        /// A window of two points over the page, all but clear.
        case cover
    }

    private(set) var parts = Set(Part.allCases)
    @ObservationIgnored private var cover: NSPanel?

    private var full: Bool { WindowChrome.shared.fullScreen }
    func has(_ part: Part) -> Bool { parts.contains(part) }
    /// The part, where it counts: in full screen.
    func applies(_ part: Part) -> Bool { full && has(part) }
    /// One of the three things of the glass look, left out.
    func drops(_ part: Part) -> Bool { applies(.glass) || applies(part) }

    // MARK: The vault

    static let note = "Long/Harbour log.md"

    /// The made-up vault in the app, copied out once so that it can be edited.
    static func vault() -> URL {
        let files = FileManager.default
        let home = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.kore.trial", isDirectory: true)
        let vault = home.appendingPathComponent("Made-up vault", isDirectory: true)
        if !files.fileExists(atPath: vault.path), let made = Bundle.main.url(forResource: "TrialVault", withExtension: nil) {
            try? files.createDirectory(at: home, withIntermediateDirectories: true)
            try? files.copyItem(at: made, to: vault)
        }
        return vault
    }

    // MARK: The cover

    func start() {
        let center = NotificationCenter.default
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow, enters = name == NSWindow.didEnterFullScreenNotification
                MainActor.assumeIsolated { Self.shared.place(over: enters ? window : nil) }
            }
        }
    }

    private func place(over window: NSWindow?) {
        if let cover {
            cover.parent?.removeChildWindow(cover)
            cover.orderOut(nil)
        }
        cover = nil
        guard let window, has(.cover) else { return }
        let panel = NSPanel(contentRect: NSRect(x: window.frame.midX, y: window.frame.midY, width: 2, height: 2),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Not wholly clear: the window server may leave out a window with nothing in it.
        panel.backgroundColor = NSColor.gray.withAlphaComponent(0.02)
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        window.addChildWindow(panel, ordered: .above)
        cover = panel
    }

    // MARK: The run by itself

    private func file(after name: String) -> URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: name), flag + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[flag + 1])
    }

    func runIfAsked() async {
        if let out = file(after: "-KoreTrialHand") { return await runByHand(out) }
        guard let out = file(after: "-KoreTrialRun"), let window = await mainWindow() else { return }
        var lines = ["start\tend\twindow\tparts\tsteps\tpoints\tmain%\tactive\tscreen"]
        func write() { try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8) }
        NSApp.activate()
        // The fast screen, whichever the window opened on.
        if let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }) {
            window.setFrame(screen.visibleFrame.insetBy(dx: 60, dy: 30), display: true)
        }
        try? await Task.sleep(for: .seconds(5))
        let all = Set(Part.allCases), single = Part.allCases.map { Set([$0]) }
        for round in 0..<2 {
            for full in [false, true] {
                guard await enter(full, window) else { lines.append("full screen \(full) refused"); write(); continue }
                var turns: [Set<Part>] = full ? [[]] + single + [all, []] : [[], all]
                // The other way round the second time, so a Mac that warms up shows as such.
                if round == 1 { turns.reverse() }
                for turn in turns {
                    parts = turn
                    place(over: full ? window : nil)
                    guard let text = MacSession.find(MacNoteTextView.self, in: window.contentView) else { lines.append("no note"); write(); return }
                    lines.append(await scroll(text, in: window, full: full))
                    write()
                }
            }
        }
        parts = all
        _ = await enter(false, window)
        lines.append("done")
        write()
        NSApp.terminate(nil)
    }

    // MARK: The run with a person's fingers

    /// Full screen by itself, then a person scrolls with the trackpad while the
    /// parts change under it, a sound at each change. Rows as in the run above:
    /// "steps" is how often the page moved, "gap" the longest wait in ms between
    /// two moves less than half a second apart.
    private func runByHand(_ out: URL) async {
        guard let window = await mainWindow() else { return }
        var lines = ["start\tend\twindow\tparts\tsteps\tpoints\tmain%\tactive\tscreen\tgap\tslow%"]
        func write() { try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8) }
        NSApp.activate()
        if let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }) {
            window.setFrame(screen.visibleFrame.insetBy(dx: 60, dy: 30), display: true)
        }
        try? await Task.sleep(for: .seconds(2))
        parts = []
        guard await enter(true, window), let text = MacSession.find(MacNoteTextView.self, in: window.contentView),
              let clip = text.enclosingScrollView?.contentView else { lines.append("no full screen"); write(); NSApp.terminate(nil); return }
        window.makeFirstResponder(text)
        let moves = Moves(clip)
        for _ in 0..<1800 where moves.count < 5 { try? await Task.sleep(for: .milliseconds(100)) }
        guard moves.count >= 5 else { lines.append("nobody scrolled"); write(); NSApp.terminate(nil); return }
        let all = Set(Part.allCases)
        // Blind: no sound tells one turn from the next, the space bar held down says "slow".
        let turns: [Set<Part>] = [[], [.blur], [], [.lift], [.cover], [.tabs], [], [.lift], [.blur], [.glass], [.cover], [.tabs]]
        let verdict = Verdict()
        for turn in turns {
            parts = turn
            place(over: window)
            let place = min(400, (text.string as NSString).length)
            text.setSelectedRange(NSRange(location: max(0, place - 40), length: 0))
            text.setSelectedRange(NSRange(location: place, length: 0))
            moves.reset()
            let began = Date(), clock = CACurrentMediaTime(), busy = Self.mainSeconds()
            // The change itself and the finger's delay are not judged.
            try? await Task.sleep(for: .milliseconds(1500))
            let held = verdict.held()
            try? await Task.sleep(for: .milliseconds(4500))
            let slow = Int((verdict.held() - held) / 4.5 * 100)
            let main = Int((Self.mainSeconds() - busy) / (CACurrentMediaTime() - clock) * 100)
            lines.append(row(from: began, window, full: true, steps: "\(moves.count)", points: moves.points, main: main) + "\t\(Int(moves.gap * 1000))\t\(slow)")
            write()
        }
        NSSound(named: "Glass")?.play()
        parts = all
        _ = await enter(false, window)
        lines.append("done")
        write()
        NSApp.terminate(nil)
    }

    /// How long the space bar has been held down so far.
    @MainActor private final class Verdict {
        private var total = 0.0
        private var since: CFTimeInterval?

        init() {
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard event.keyCode == 49 else { return event }
                let down = event.type == .keyDown
                MainActor.assumeIsolated { self?.press(down) }
                return nil
            }
        }

        func held() -> Double { total + (since.map { CACurrentMediaTime() - $0 } ?? 0) }

        private func press(_ down: Bool) {
            if down { since = since ?? CACurrentMediaTime() } else { total = held(); since = nil }
        }
    }

    /// How a page moved: each new place of its clip view.
    @MainActor private final class Moves {
        private(set) var count = 0
        private(set) var points = 0.0
        private(set) var gap = 0.0
        private var last: (y: CGFloat, at: CFTimeInterval)

        init(_ clip: NSClipView) {
            last = (clip.bounds.minY, CACurrentMediaTime())
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self, weak clip] _ in
                MainActor.assumeIsolated { if let clip { self?.moved(to: clip.bounds.minY) } }
            }
        }

        func reset() { (count, points, gap) = (0, 0, 0) }

        private func moved(to y: CGFloat) {
            guard y != last.y else { return }
            let now = CACurrentMediaTime()
            count += 1
            points += abs(y - last.y)
            if now - last.at < 0.5 { gap = max(gap, now - last.at) }
            last = (y, now)
        }
    }

    private func row(from began: Date, _ window: NSWindow, full: Bool, steps: String, points: Double, main: Int) -> String {
        let time = { (date: Date) in String(format: "%.3f", date.timeIntervalSince1970) }
        let names = parts.isEmpty ? "none" : parts.count == Part.allCases.count ? "all" : parts.map(\.rawValue).sorted().joined(separator: "+")
        return [time(began), time(Date()), full ? "full" : "window", names, steps, "\(Int(points))", "\(main)", "\(NSApp.isActive)",
                "\(Int(window.screen?.frame.width ?? 0))@\(window.screen?.maximumFramesPerSecond ?? 0)"].joined(separator: "\t")
    }

    private func mainWindow() async -> NSWindow? {
        for _ in 0..<100 {
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }),
               MacSession.find(MacNoteTextView.self, in: window.contentView) != nil { return window }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func enter(_ full: Bool, _ window: NSWindow) async -> Bool {
        func isFull() -> Bool { window.styleMask.contains(.fullScreen) }
        if isFull() != full {
            window.toggleFullScreen(nil)
            for _ in 0..<60 where isFull() != full { try? await Task.sleep(for: .milliseconds(100)) }
        }
        try? await Task.sleep(for: .seconds(2))
        return isFull() == full
    }

    /// Four seconds of wheel over the note, the caret in the text.
    private func scroll(_ text: MacNoteTextView, in window: NSWindow, full: Bool) async -> String {
        guard let page = text.enclosingScrollView, let top = NSScreen.screens.first?.frame.maxY else { return "no page" }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        // Away and back, so the caret is placed anew with this turn's parts.
        let place = min(400, (text.string as NSString).length)
        text.setSelectedRange(NSRange(location: max(0, place - 40), length: 0))
        try? await Task.sleep(for: .milliseconds(200))
        text.setSelectedRange(NSRange(location: place, length: 0))
        try? await Task.sleep(for: .milliseconds(1300))
        let clip = page.contentView
        let middle = window.convertPoint(toScreen: clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil))
        let began = Date(), clock = CACurrentMediaTime(), busy = Self.mainSeconds()
        var steps = 0, travelled = 0.0, last = clip.bounds.minY, moves = true
        while CACurrentMediaTime() - clock < 4 {
            try? await Task.sleep(for: .milliseconds(8))
            guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: steps / 80 % 2 == 0 ? -30 : 30, wheel2: 0, wheel3: 0) else { break }
            wheel.location = CGPoint(x: middle.x, y: top - middle.y)
            for field in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent] {
                wheel.setIntegerValueField(field, value: Int64(window.windowNumber))
            }
            if moves, let event = NSEvent(cgEvent: wheel), event.window === window { window.sendEvent(event) } else {
                // The wheel does not reach the page: moved by hand, the pace held as an input holds it.
                moves = false
                FrameMeter.shared.hold(for: FrameMeter.afterInput, in: window)
                let y = min(max(0, clip.bounds.minY + (steps / 80 % 2 == 0 ? 30 : -30)), max(0, (page.documentView?.frame.height ?? 0) - clip.bounds.height))
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
                page.reflectScrolledClipView(clip)
            }
            steps += 1
            if steps == 20, travelled == 0 { moves = false }
            travelled += abs(clip.bounds.minY - last)
            last = clip.bounds.minY
        }
        let seconds = CACurrentMediaTime() - clock, main = Int((Self.mainSeconds() - busy) / seconds * 100)
        return row(from: began, window, full: full, steps: "\(steps)\(moves ? "" : " by hand")", points: travelled, main: main)
    }

    /// The main thread's time on a processor so far.
    private static func mainSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
}
