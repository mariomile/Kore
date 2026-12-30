#if KORE_BENCH
import AppKit
import SwiftUI
import WebKit

/// Speed against Tauri: `-KoreBench <file.json>` runs the scenarios of
/// Tauri's performance gate (apps/desktop/e2e/perf-gate.mjs) on the same
/// `?seed=obsidian` vault, written to disk, and writes the medians. Each
/// time runs from the action to the frame after the change is on screen
/// (the window drawn), as the gate's `paintedWhen`. Never on in normal use.
@MainActor
struct Bench {
    let session: MacSession
    let store: VaultStore
    let window: NSWindow
    var samples: [String: [Double]] = [:]
    /// The last timeToShow's part before the frame: the app's own work
    /// (main thread, the page built and the text in), apart from drawing,
    /// which on the runner's GPU-less VM is software and slow for everyone.
    final class Split { var ready = 0.0 }
    let split = Split()

    static func runIfAsked(_ session: MacSession) async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-KoreBench"), i + 1 < args.count else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        let out = URL(fileURLWithPath: args[i + 1])
        // No App Nap and no timer coalescing: they would stretch every wait.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Kore bench")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        // The list read: launch → every note listed.
        var waited = 0
        while session.store?.loaded != true, waited < 600_000 {
            try? await Task.sleep(for: .milliseconds(10)); waited += 10
        }
        let listed = Self.sinceLaunch()
        guard let store = session.store,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
            print("[kore-bench] no vault or window"); exit(1)
        }
        NSApp.activate()
        let visible = window.screen?.visibleFrame ?? .zero
        window.setFrame(NSRect(x: visible.minX, y: visible.minY, width: min(1440, visible.width), height: min(900, visible.height)), display: true)
        try? await Task.sleep(for: .seconds(3))
        var bench = Bench(session: session, store: store, window: window)
        bench.record("startupList", listed)
        await bench.run()
        // Weight: memory in use and CPU while idle (5 s doing nothing).
        bench.record("memoryMB", Self.footprintMB())
        let cpu0 = Self.cpuSeconds()
        try? await Task.sleep(for: .seconds(5))
        bench.record("idleCPUPercent", (Self.cpuSeconds() - cpu0) / 5 * 100)
        for row in Perf.shared.summary().sorted(by: { $0.name < $1.name }) {
            print("[kore-bench] perf \(row.name) n=\(row.count) median=\(String(format: "%.1f", row.median)) p95=\(String(format: "%.1f", row.p95))")
        }
        let result: [String: Any] = [
            "notes": store.notes.count,
            "metrics": bench.samples.mapValues { values in ["median": Self.median(values), "p95": Self.percentile(values, 0.95), "values": values] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: out)
            print("[kore-bench] " + (String(data: data, encoding: .utf8) ?? ""))
        }
        exit(0)
    }

    mutating func record(_ metric: String, _ ms: Double) {
        samples[metric, default: []].append(ms)
        print("[kore-bench] \(metric) \(String(format: "%.1f", ms))")
    }

    mutating func record(_ action: String, _ motion: Motion) {
        record("action." + action, motion.ms)
        record("turn." + action, motion.turn)
        record("lost." + action, motion.lost)
    }

    // MARK: Scenarios (perf-gate.mjs, in its order)

    var collectionKey: String? {
        ["project", "type/project"].first { store.type($0) != nil }
    }

    mutating func run() async {
        if UserDefaults.standard.bool(forKey: "KoreBenchPages") { await pages(); return }
        // `-KoreBenchFocus YES`: only the key actions and the media note
        // (backlinks), for ci/ab-compare.mjs's runs of two builds side by side.
        // `-KoreBenchFocus store`: only the saves, the searches and a sync.
        // `-KoreBenchFocus open`: only notes and tabs opening, typing and scrolling, on more notes.
        // `-KoreBenchFocus hub`: only the note 150 others link to (with
        // `-KoreBenchProfile YES`, where its time goes too).
        // `-KoreBenchFocus map`: only the Graph: the whole vault moved, zoomed
        // and brought back, then typing in a note beside it.
        // `-KoreBenchFocus ink`: only a week of agents' writes to one long note.
        let focus = UserDefaults.standard.string(forKey: "KoreBenchFocus")
        switch focus {
        case "store": return await storeWork(profiled: true)
        case "ink": return await ink()
        case "map": return await map()
        case "hub": return await hub(profiled: UserDefaults.standard.bool(forKey: "KoreBenchProfile"))
        default: break
        }
        if UserDefaults.standard.bool(forKey: "KoreBenchFocus") {
            await actions()
            await folds()
            await media()
            await hub()
            return
        }
        // `-KoreBenchProfile YES`: only where the slow actions spend their time.
        if UserDefaults.standard.bool(forKey: "KoreBenchProfile") {
            await profileActions()
            await folds()
            return
        }
        let files = Self.markdown(in: store.vault.root)
        let plain = files.filter { $0.path.hasPrefix("Knowledge/") }.map(\.path).sorted().prefix(focus == "open" ? 20 : 5)
        let bySize = files.sorted { $0.size > $1.size }
        guard bySize.count >= 2 else { return }
        let huge = bySize[0].path, long = bySize[1].path
        print("[kore-bench] huge \(huge) (\(bySize[0].size) B), long \(long) (\(bySize[1].size) B)")

        // Note open: a fresh note in a new tab each sample, as the gate's links do.
        var tabs: [(MacTab.ID, String)] = []
        for path in plain {
            let snippet = snippet(of: path)
            let ms = await timeToShow(snippet) { session.newTab(.note(path)) }
            record("noteOpen", ms)
            record("noteOpenReady", split.ready)
            tabs.append((session.tabs.front.id, path))
            await settle()
        }
        // Tab switch: back through those tabs.
        for (id, path) in tabs.reversed() {
            let ms = await timeToShow(snippet(of: path)) { session.tabs.select(id) }
            record("tabSwitch", ms)
            record("tabSwitchReady", split.ready)
            await settle()
        }
        // Huge note open: away and back, so each sample builds it anew.
        let hugeSnippet = snippet(of: huge)
        for path in plain.prefix(3) {
            record("hugeNoteOpen", await timeToShow(hugeSnippet) { session.go(.note(huge)) })
            record("hugeNoteOpenReady", split.ready)
            await settle()
            _ = await timeToShow(snippet(of: path)) { session.go(.note(path)) }
            await settle()
        }
        await typing(long, keystroke: "keystroke", save: "saveBlock")
        await typing(huge, keystroke: "hugeNoteKeystroke", save: nil)
        await noteScroll(huge)
        await listScroll()
        if focus == "open" { return }
        if let collectionKey {
            session.split(.right, route: .type(collectionKey))
            await settle()
            if session.tabs.front.isSplit {
                let panes = Self.all(PaneBox.self, in: window.contentView)
                if let left = panes.first(where: { $0.pane != session.tabs.front.focus }),
                   let scroll = Self.all(NSTableView.self, in: left).first?.enclosingScrollView {
                    await scrollPasses(scroll, metric: "splitListScrollFrame", step: 400, turn: true)
                }
                session.tabs.front.remove(session.tabs.front.focus)
            }
        }
        await settingsScroll()
        await actions()
        await folds()
        await media()
        await hub()
        await storeWork()
        // After the numbers (a sample pauses the app): where the main
        // thread's time goes after a save and in the list scroll.
        await profile(long)
        await profileOpen(huge, away: plain.first ?? long)
        await profileTabs(Array(plain.prefix(2)))
        await profileActions()
        await profileBack()
        await profileSettingsClose()
    }

    /// The same few actions in a vault with live pages and without
    /// (`-KoreBenchPages YES`, ci/page-gate.mjs compares the two): a page
    /// costs nothing until it is open. Then one open: how soon it shows, and
    /// the keys of a note it reads, typed beside it.
    mutating func pages() async {
        let files = Self.markdown(in: store.vault.root)
        let plain = files.filter { $0.path.hasPrefix("Notes/") }.sorted { $0.size > $1.size }.prefix(5).map(\.path)
        guard let long = plain.first, let away = plain.last, let day = files.map(\.path).filter({ $0.hasPrefix("daily/") }).max() else { return }
        for _ in 0..<2 {
            var tabs: [(MacTab.ID, String)] = []
            for path in plain {
                record("noteOpen", await timeToShow(snippet(of: path)) { session.newTab(.note(path)) })
                tabs.append((session.tabs.front.id, path))
                await settle()
            }
            for (id, path) in tabs.reversed() {
                record("tabSwitch", await timeToShow(snippet(of: path)) { session.tabs.select(id) })
                await settle()
            }
            for (id, _) in tabs { session.tabs.close(id) }
        }
        await typing(long, keystroke: "keystroke", save: "saveBlock")
        await typing(day, keystroke: "dayKeystroke", save: "daySaveBlock")
        // What a page is measured against: a note in its place.
        session.newTab(.note(away)); await settle()
        await besides("Note", day, plain)

        let page = "Pages/People 1.html"
        guard let html = try? String(contentsOf: store.vault.url(for: page), encoding: .utf8), case .live(let manifest) = LivePageFile(html: html) else { return }
        LivePageMemory(page: page, vault: store.vaultID).allow(manifest.reads)
        session.newTab(.note(away)); await settle()
        for _ in 0..<4 {
            session.go(.note(away)); await settle()
            let t0 = CACurrentMediaTime()
            let turn = await measured { session.go(.file(page)) }.turn
            record("pageTurn", turn)
            while await !showsPage(), CACurrentMediaTime() - t0 < 20 { try? await Task.sleep(for: .milliseconds(5)) }
            print("[kore-bench] page drawn by \(Int((CACurrentMediaTime() - t0) * 1000)) ms")
            await settle()
        }
        await besides("Page", day, plain)
        let shows = await showsPage()
        print("[kore-bench] page still beside: \(shows), window seen: \(window.occlusionState.contains(.visible))")
    }

    /// With `kind` in front: today beside it, typed in, then back and forth
    /// over that split: a note opens in a new tab, the split comes back.
    mutating func besides(_ kind: String, _ day: String, _ notes: [String]) async {
        session.split(.right, route: .note(day)); await settle()
        await typing(day, keystroke: "keystrokeBeside\(kind)", save: "saveBlockBeside\(kind)")
        let split = session.tabs.front.id
        for path in notes {
            record("noteOpenFrom\(kind)", await timeToShow(snippet(of: path)) { session.newTab(.note(path)) })
            let opened = session.tabs.front.id
            await settle()
            record("tabSwitchTo\(kind)", await timeToShow(snippet(of: day)) { session.tabs.select(split) })
            await settle()
            session.tabs.close(opened)
        }
    }

    func showsPage() async -> Bool {
        guard let view = Self.all(WKWebView.self, in: window.contentView).first(where: { Self.shown($0) }) else { return false }
        return ((try? await view.evaluateJavaScript("document.querySelectorAll('.person').length")) as? Int ?? 0) > 0
    }
}
#endif
