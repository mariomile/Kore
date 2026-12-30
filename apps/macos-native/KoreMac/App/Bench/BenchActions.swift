#if KORE_BENCH
import AppKit
import SwiftUI

/// The key actions and what each costs, with the runner's own speed beside them.
@MainActor
extension Bench {
    /// The key actions Mario feels, each nine times: the time from asking to
    /// the drawn frame (`action.<name>`), and the longest main-thread turn
    /// while it settles, its animation included (`turn.<name>`). A turn over
    /// 8.3 ms is a frame missed at 120 Hz. ci/frame-budgets.json holds the
    /// ceilings, which only ever go down.
    mutating func actions() async {
        let session = session
        session.go(.today); await settle()
        let accent = UserDefaults.standard.string(forKey: MacAppearance.accentKey)
        var steps: [(String, () -> Void)] = [
            ("sidebarClose", { session.showsSidebar = false }),
            ("sidebarOpen", { session.showsSidebar = true }),
            ("monthOpen", { session.showsMonth = true }),
            ("monthClose", { session.showsMonth = false }),
            // The page changes, each round in a tab of its own: All notes,
            // Graph and Tasks are built fresh every time, Daily and Back
            // return to the page the tab already holds (MainWindow's
            // KeptPages).
            ("", { session.newTab(.today) }),
            ("pageAllNotes", { session.go(.allNotes) }),
            ("pageDaily", { session.go(.today) }),
            ("pageGraph", { session.go(.graph) }),
            ("pageTasks", { session.go(.tasks) }),
            ("pageBack", { session.go(.today) }),
            ("settingsOpen", { session.showsSettings = true }),
            ("settingsAccent", {
                let next = UserDefaults.standard.string(forKey: MacAppearance.accentKey) == "teal" ? "indigo" : "teal"
                UserDefaults.standard.set(next, forKey: MacAppearance.accentKey)
                MacAppearance.accentChanged()
            }),
            ("settingsClose", { session.showsSettings = false }),
        ]
        steps.append(("splitRight", { session.split(.right) }))
        if let collectionKey {
            steps.append(("collection", {
                Perf.shared.begin("collectionMetadata")
                session.go(.type(collectionKey))
            }))
        }
        let rounds = UserDefaults.standard.integer(forKey: "KoreBenchRounds")
        for _ in 0..<(rounds > 0 ? rounds : 9) {
            record("runner.reference", reference())
            // Its pages freed and the window quiet before the round is timed.
            await settle()
            for (name, step) in steps {
                guard !name.isEmpty else { step(); await settle(); continue }
                let missed = FrameMeter.shared.dropped
                let panel = name.hasPrefix("sidebar")
                let motion = await measured(step, panel: panel)
                if let settled = motion.settled { record("settled." + name, settled) }
                if name == "collection", Perf.shared.elapsed("collectionMetadata") == nil,
                   let read = Perf.shared.samples.last(where: { $0.name == "collectionMetadata" }) {
                    record("collectionMetadata", read.ms)
                }
                // Until the page itself is on screen, whichever turn it came in.
                if name.hasPrefix("page") || name == "collection",
                   let shown = Perf.shared.samples.last(where: { $0.name.hasPrefix("action.open.") }) {
                    record("shown." + name, shown.ms)
                }
                record(name, motion)
                // Frames the display link saw missed (a VM's display, so a guide only).
                record("drop." + name, Double(FrameMeter.shared.dropped - missed))
            }
            session.tabs.close(session.tabs.front.id)
        }
        if let accent { UserDefaults.standard.set(accent, forKey: MacAppearance.accentKey) } else { UserDefaults.standard.removeObject(forKey: MacAppearance.accentKey) }
        MacAppearance.accentChanged()
        await settle()
    }

    /// The sections of a project's page, folded and opened: its properties,
    /// then its backlinks, days that name it eight times each (ci/seed-media.py).
    mutating func folds() async {
        let page = "Media/Project.md"
        guard FileManager.default.fileExists(atPath: store.vault.url(for: page).path) else { return }
        let session = session, prefs = PropertyPanelPrefs.shared
        if prefs.isFolded(page) { prefs.toggleFold(page) }
        session.backlinksOpen = false
        session.go(.note(page))
        await settle()
        let steps: [(String, () -> Void)] = [
            ("propertiesClose", { PageFold.perform { prefs.toggleFold(page) } }),
            ("propertiesOpen", { PageFold.perform { prefs.toggleFold(page) } }),
            ("backlinksOpen", { PageFold.perform(.foot) { session.backlinksOpen = true } }),
            ("backlinksClose", { PageFold.perform(.foot) { session.backlinksOpen = false } }),
        ]
        for _ in 0..<5 {
            for (name, step) in steps {
                let motion = await measured(step)
                record(name, motion)
            }
        }
        await profileFolds(steps)
    }

    /// How fast this runner is right now: a fixed SwiftUI page (150 rows)
    /// laid out and drawn into a bitmap off screen, the kind of work every
    /// key action is made of. Runners differ by up to 60% and the gate
    /// scales its ceilings by this (ci/frame-gate.mjs), so a slow machine
    /// does not read as Kore getting slower, nor a fast one hide a slowdown.
    func reference() -> Double {
        let rows = VStack(alignment: .leading, spacing: 4) {
            ForEach(0..<150, id: \.self) { i in
                HStack(spacing: 8) {
                    Circle().fill(Color.gray.opacity(0.3)).frame(width: 16, height: 16)
                    Text("Reference row \(i) with a little text to shape").font(.system(size: 14))
                    Spacer(minLength: 0)
                    Text("Dec \(i % 28 + 1)").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.08)))
            }
        }
        // The fastest of five: a pause from elsewhere on the machine only ever adds.
        var best = Double.infinity
        for _ in 0..<5 {
            let t0 = CACurrentMediaTime()
            autoreleasepool {
                let host = NSHostingView(rootView: rows.panelWidth(800))
                host.frame = NSRect(x: 0, y: 0, width: 800, height: 6_000)
                host.layoutSubtreeIfNeeded()
                if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                }
            }
            best = min(best, (CACurrentMediaTime() - t0) * 1000)
        }
        return best
    }

    /// What one action cost: `ms` to its drawn frame, its longest `turn` of
    /// the main thread, and the frames of a 120 Hz screen `lost` to every turn
    /// longer than one, its whole motion long. The last needs no display, so
    /// a runner without one counts it too.
    struct Motion {
        let ms, turn, lost: Double
        let settled: Double?
    }

    /// `action` to its drawn frame, then the longest run-loop turn of the
    /// main thread over the next 700 ms (a spring settles in 400).
    func measured(_ action: () -> Void, panel: Bool = false) async -> Motion {
        final class Turns {
            var start = 0.0, worst = 0.0, lost = 0
            func end() {
                let took = CACurrentMediaTime() - start
                worst = max(worst, took)
                lost += Int(took * 120)
            }
        }
        let turns = Turns()
        // Last of the before-waiting observers, so Core Animation's commit
        // (layout and drawing of the turn) counts in the turn.
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { _, _ in turns.start = CACurrentMediaTime() }
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            if turns.start > 0 { turns.end() }
        }
        let t0 = CACurrentMediaTime()
        turns.start = t0
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
        action()
        await nextFrame()
        let ms = (CACurrentMediaTime() - t0) * 1000
        // Until the card is seen in its place, within half a point. Its
        // spring stays on the layer after that, for as long as nothing else
        // has Core Animation look. Keep the same 700 ms observation window.
        let deadline = CACurrentMediaTime() + 0.7
        var settled: Double?
        if panel, let layer = MacSession.find(PaneArea.self, in: window.contentView)?.layer {
            while let seen = layer.presentation()?.frame, !Self.isClose(seen, layer.frame), CACurrentMediaTime() < deadline {
                try? await Task.sleep(for: .milliseconds(8))
            }
            settled = (CACurrentMediaTime() - t0) * 1000
        }
        try? await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime())))
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), sleep, .commonModes)
        try? await Task.sleep(for: .milliseconds(300))
        return Motion(ms: ms, turn: turns.worst * 1000, lost: Double(turns.lost), settled: settled)
    }

    static func isClose(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.minX - other.minX) < 0.5 && abs(one.maxX - other.maxX) < 0.5
    }
}
#endif
