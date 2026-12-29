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
    private var samples: [String: [Double]] = [:]
    /// The last timeToShow's part before the frame: the app's own work
    /// (main thread, the page built and the text in), apart from drawing,
    /// which on the runner's GPU-less VM is software and slow for everyone.
    final class Split { var ready = 0.0 }
    private let split = Split()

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

    private mutating func record(_ metric: String, _ ms: Double) {
        samples[metric, default: []].append(ms)
        print("[kore-bench] \(metric) \(String(format: "%.1f", ms))")
    }

    private mutating func record(_ action: String, _ motion: Motion) {
        record("action." + action, motion.ms)
        record("turn." + action, motion.turn)
        record("lost." + action, motion.lost)
    }

    // MARK: Scenarios (perf-gate.mjs, in its order)

    private var collectionKey: String? {
        ["project", "type/project"].first { store.type($0) != nil }
    }

    private mutating func run() async {
        if UserDefaults.standard.bool(forKey: "KoreBenchPages") { await pages(); return }
        // `-KoreBenchFocus YES`: only the key actions and the media note
        // (backlinks), for ci/ab-compare.mjs's runs of two builds side by side.
        // `-KoreBenchFocus store`: only the saves, the searches and a sync.
        // `-KoreBenchFocus open`: only notes and tabs opening, typing and scrolling, on more notes.
        // `-KoreBenchFocus hub`: only the note 150 others link to (with
        // `-KoreBenchProfile YES`, where its time goes too).
        // `-KoreBenchFocus map`: only the Graph: the whole vault moved, zoomed
        // and brought back, then typing in a note beside it.
        // `-KoreBenchFocus reading`: only pages scrolled the moment they
        // open, a long and a short note scrolled whole, the pointer over their
        // lines and quick open typed over them, without and with an accessibility
        // client (ci/seed-long-note.py makes the notes).
        // `-KoreBenchFocus quick`: of those, only quick open typed over a short
        // and a long note, no pointer moved (with `-KoreBenchProfile YES`,
        // where its time goes too).
        // `-KoreBenchFocus outside`: only another app's writes while a hub note
        // is open and Kore idle (ci/seed-hub-note.py makes the hub).
        // `-KoreBenchFocus lists`: only All notes as cards and Tasks scrolled
        // at a hand's speed, over rows never shown and back (ci/seed-tasks.py
        // makes the tasks), and All notes as a list to compare with.
        // `-KoreBenchFocus ink`: only a week of agents' writes to one long note.
        let focus = UserDefaults.standard.string(forKey: "KoreBenchFocus")
        switch focus {
        case "store": return await storeWork(profiled: true)
        case "ink": return await ink()
        case "map": return await map()
        case "reading": return await reading()
        case "quick": return await quickOpen()
        case "outside": return await outsideWrites()
        case "lists": return await lists()
        case "scroll": return await liveScroll()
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
            tabs.append((session.tabs[session.active].id, path))
            await settle()
        }
        // Tab switch: back through those tabs.
        for (id, path) in tabs.reversed() {
            let ms = await timeToShow(snippet(of: path)) { session.select(id) }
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
            if session.tabs[session.active].isSplit {
                let panes = Self.all(PaneBox.self, in: window.contentView)
                if let left = panes.first(where: { $0.pane != session.tabs[session.active].focus }),
                   let scroll = Self.all(NSTableView.self, in: left).first?.enclosingScrollView {
                    await scrollPasses(scroll, metric: "splitListScrollFrame", step: 400, turn: true)
                }
                session.closePane(session.tabs[session.active].focus)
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
    private mutating func pages() async {
        let files = Self.markdown(in: store.vault.root)
        let plain = files.filter { $0.path.hasPrefix("Notes/") }.sorted { $0.size > $1.size }.prefix(5).map(\.path)
        guard let long = plain.first, let away = plain.last, let day = files.map(\.path).filter({ $0.hasPrefix("daily/") }).max() else { return }
        for _ in 0..<2 {
            var tabs: [(MacTab.ID, String)] = []
            for path in plain {
                record("noteOpen", await timeToShow(snippet(of: path)) { session.newTab(.note(path)) })
                tabs.append((session.tabs[session.active].id, path))
                await settle()
            }
            for (id, path) in tabs.reversed() {
                record("tabSwitch", await timeToShow(snippet(of: path)) { session.select(id) })
                await settle()
            }
            for (id, _) in tabs { session.close(id) }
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
    private mutating func besides(_ kind: String, _ day: String, _ notes: [String]) async {
        session.split(.right, route: .note(day)); await settle()
        await typing(day, keystroke: "keystrokeBeside\(kind)", save: "saveBlockBeside\(kind)")
        let split = session.tabs[session.active].id
        for path in notes {
            record("noteOpenFrom\(kind)", await timeToShow(snippet(of: path)) { session.newTab(.note(path)) })
            let opened = session.tabs[session.active].id
            await settle()
            record("tabSwitchTo\(kind)", await timeToShow(snippet(of: day)) { session.select(split) })
            await settle()
            session.close(opened)
        }
    }

    private func showsPage() async -> Bool {
        guard let view = Self.all(WKWebView.self, in: window.contentView).first(where: { Self.shown($0) }) else { return false }
        return ((try? await view.evaluateJavaScript("document.querySelectorAll('.person').length")) as? Int ?? 0) > 0
    }

    /// Where the main thread's time goes in the slowest key actions, each
    /// done and undone six times under `sample`.
    private func profileActions() async {
        let session = session
        var pairs: [(String, () -> Void, () -> Void)] = [
            ("page all notes", { session.go(.allNotes) }, { session.go(.today) }),
            // A fresh tab each time: the page's first build, as the timed round sees it.
            ("page all notes first", { session.newTab(.allNotes) }, { session.closeActiveTab() }),
            ("page tasks first", { session.newTab(.tasks) }, { session.closeActiveTab() }),
            ("page graph first", { session.newTab(.graph) }, { session.closeActiveTab() }),
            ("page tasks", { session.go(.tasks) }, { session.go(.today) }),
            ("sidebar", { session.showsSidebar = false }, { session.showsSidebar = true }),
            ("month", { session.showsMonth = true }, { session.showsMonth = false }),
            ("settings accent", {
                session.showsSettings = true
                let next = UserDefaults.standard.string(forKey: MacAppearance.accentKey) == "teal" ? "indigo" : "teal"
                UserDefaults.standard.set(next, forKey: MacAppearance.accentKey)
                MacAppearance.accentChanged()
            }, { session.showsSettings = false }),
            ("split right", { session.split(.right) }, { session.closePane(session.tabs[session.active].focus) }),
        ]
        if let collectionKey {
            pairs.append(("collection first", { session.newTab(.type(collectionKey)) }, { session.closeActiveTab() }))
        }
        session.go(.today); await settle()
        for (label, there, back) in pairs {
            let sampler = Self.startSample(seconds: 4)
            for _ in 0..<6 {
                there(); await nextFrame(); try? await Task.sleep(for: .milliseconds(250))
                back(); await nextFrame(); try? await Task.sleep(for: .milliseconds(250))
            }
            // The cost spreads over many small views: show them all.
            Self.printMain(await Self.finish(sampler), label: label, minimum: 4)
        }
    }

    /// Where the main thread's time goes on Back to a kept Daily, as the
    /// timed round does it: a fresh tab, three pages built, then Back.
    private func profileBack() async {
        let session = session
        for _ in 0..<2 {
            session.newTab(.today); await settle()
            for route in [MacRoute.allNotes, .graph, .tasks] { session.go(route); await settle() }
            let sampler = Self.startSample(seconds: 1)
            // The sampler attached before the action.
            try? await Task.sleep(for: .milliseconds(300))
            session.go(.today)
            Self.printMain(await Self.finish(sampler), label: "page back", minimum: 3)
            session.closeActiveTab(); await settle()
        }
    }

    /// Where the main thread's time goes while Settings goes back into its
    /// button, the open kept out of the sample.
    private func profileSettingsClose() async {
        let session = session
        for _ in 0..<3 {
            session.showsSettings = true; await settle()
            let sampler = Self.startSample(seconds: 1)
            try? await Task.sleep(for: .milliseconds(300))
            session.showsSettings = false
            Self.printMain(await Self.finish(sampler), label: "settings close", minimum: 3)
            await settle()
        }
    }

    /// Where the main thread's time goes on a switch between two kept tabs.
    private mutating func profileTabs(_ paths: [String]) async {
        guard paths.count == 2 else { return }
        session.newTab(.note(paths[0])); await settle()
        let first = session.tabs[session.active].id
        session.newTab(.note(paths[1])); await settle()
        let second = session.tabs[session.active].id
        let sampler = Self.startSample(seconds: 3)
        for _ in 0..<12 {
            _ = await timeToShow(snippet(of: paths[0])) { session.select(first) }
            _ = await timeToShow(snippet(of: paths[1])) { session.select(second) }
        }
        Self.printMain(await Self.finish(sampler), label: "tab switch")
    }

    /// Where the main thread's time goes while the huge note opens.
    private mutating func profileOpen(_ path: String, away: String) async {
        let sampler = Self.startSample(seconds: 3)
        for _ in 0..<4 {
            _ = await timeToShow(snippet(of: path)) { session.go(.note(path)) }
            _ = await timeToShow(snippet(of: away)) { session.go(.note(away)) }
        }
        Self.printMain(await Self.finish(sampler), label: "huge note open")
    }

    private mutating func profile(_ path: String) async {
        let snippet = snippet(of: path)
        _ = await timeToShow(snippet) { session.go(.note(path)) }
        await settle()
        if let text = visibleTextViews().first(where: { $0.string.contains(snippet) }) {
            window.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: (text.string as NSString).range(of: snippet).location, length: 0))
            for character in "profiling the save " {
                text.insertText(String(character), replacementRange: text.selectedRange())
                try? await Task.sleep(for: .milliseconds(60))
            }
            Self.printMain(await Self.sample(seconds: 2), label: "after typing")
        }
        session.go(.allNotes)
        try? await Task.sleep(for: .seconds(2))
        let scrolls = Self.all(NSScrollView.self, in: window.contentView).filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor }
        guard let scroll = scrolls.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        let sampler = Self.startSample(seconds: 3)
        let clip = scroll.contentView
        for _ in 0..<60 {
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 400))
            scroll.reflectScrolledClipView(clip)
            await nextFrame()
            try? await Task.sleep(for: .milliseconds(40))
        }
        Self.printMain(await Self.finish(sampler), label: "list scroll")
    }

    /// Typing at human speed, three bursts: each key's time to the drawn
    /// frame; then the longest main-thread block in the quiet after.
    private mutating func typing(_ path: String, keystroke: String, save: String?) async {
        let snippet = snippet(of: path)
        _ = await timeToShow(snippet) { session.go(.note(path)) }
        await settle()
        guard let text = visibleTextViews().first(where: { $0.string.contains(snippet) }) else { return }
        let start = (text.string as NSString).range(of: snippet).location
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: start, length: 0))
        let typed = "the quick brown fox "
        let updates = EditorUpdates.count
        defer { record(keystroke + "EditorUpdatesPerKey", Double(EditorUpdates.count - updates) / Double(3 * typed.count)) }
        for _ in 0..<3 {
            var keys: [Double] = []
            for character in typed {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: String(character),
                                                   charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: 0) else { continue }
                let t0 = CACurrentMediaTime()
                window.sendEvent(event)
                await nextFrame()
                keys.append((CACurrentMediaTime() - t0) * 1000)
                try? await Task.sleep(for: .milliseconds(90))
            }
            // Preserve the burst median for existing comparisons and keep
            // single-key stalls visible in the distribution as well.
            samples[keystroke + ".perKey", default: []].append(contentsOf: keys)
            record(keystroke, Self.median(keys))
            let block = await longestBlock(for: 3)
            if let save { record(save, block) }
        }
        let saved = (try? String(contentsOf: store.vault.url(for: path), encoding: .utf8))?.contains(typed.trimmingCharacters(in: .whitespaces)) == true
        print("[kore-bench] typed into \(path) saved=\(saved)")
    }

    /// The store's own costs: a save with the vault's lists open in other
    /// tabs, then with Tasks beside the note; ⌘K's first answer with the
    /// vault quiet, then while 200 notes a sync wrote are read, and the main
    /// thread's longest block in that sync. Uses only what older builds have
    /// too: the A/B runs this file in both.
    private mutating func storeWork(profiled: Bool = false) async {
        let files = Self.markdown(in: store.vault.root).filter { !$0.path.hasPrefix("Media/") }.sorted { $0.size > $1.size }
        guard files.count > 260 else { return }
        let note = files[1].path, synced = files[50..<250].map(\.path)
        let before = Set(session.tabs.map(\.id))
        defer { for tab in session.tabs where !before.contains(tab.id) { session.close(tab.id) } }
        for route in [MacRoute.allNotes, .tasks, .today] { session.newTab(route); await settle() }
        session.newTab(.note(note)); await settle()
        await typing(note, keystroke: "keptPagesKeystroke", save: "keptPagesSaveBlock")
        if profiled { await profileSave(note, label: "save, kept pages") }
        session.closeActiveTab(); await settle()
        session.newTab(.tasks); await settle()
        session.split(.right, route: .note(note)); await settle()
        await typing(note, keystroke: "besideTasksKeystroke", save: "besideTasksSaveBlock")
        if profiled { await profileSave(note, label: "save, Tasks beside") }
        session.closeActiveTab(); await settle()

        let store = store, vault = store.vault
        for _ in 0..<5 {
            // The answer alone, to tell its cost from the panel's.
            let start = CACurrentMediaTime()
            _ = await store.lookup("design")
            record("lookupQuiet", (CACurrentMediaTime() - start) * 1000)
            await quickSearch("searchQuiet")
        }
        for round in 0..<6 {
            let line = "\nSynced.\n"
            await Task.detached(priority: .userInitiated) {
                for path in synced {
                    guard let text = try? vault.read(path) else { continue }
                    let next = round.isMultiple(of: 2) ? text + line : text.hasSuffix(line) ? String(text.dropLast(line.count)) : text
                    try? next.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
                }
            }.value
            let sync = Task { await store.notesChangedOnDisk(synced, removed: []) }
            // The sync tells the index first; the search is asked behind it.
            try? await Task.sleep(for: .milliseconds(20))
            if round < 3 {
                await quickSearch("searchInSync")
            } else {
                record("syncBlock", await longestBlock(for: 3))
            }
            await sync.value
            await settle()
        }
    }

    /// The whole vault's map under the fingers: each step's time to the drawn
    /// frame, the longest turn while it comes back to the whole vault, and a
    /// note typed in beside it, whose every save asks for a new map.
    private mutating func map() async {
        session.newTab(.graph)
        // The first map is worked out off the main thread, then kept.
        record("mapFirst", await longestBlock(for: 12))
        guard let wheel = Self.all(ScrollWheel.WheelView.self, in: window.contentView).first(where: Self.shown) else {
            return print("[kore-bench] no map found")
        }
        let middle = CGPoint(x: wheel.bounds.midX, y: wheel.bounds.midY)
        for _ in 0..<3 {
            await mapSteps(wheel, "mapPan", (0..<40).map { (CGSize(width: $0 % 20 < 10 ? 16 : -16, height: 6), false) }, at: middle)
            await mapSteps(wheel, "mapZoom", (0..<60).map { (CGSize(width: 0, height: $0 < 30 ? 14 : -14), true) }, at: middle)
            // Far enough for nothing to be under the double click that brings it back.
            wheel.action?(CGSize(width: 6_000, height: 0), middle, false)
            await settle()
            let missed = FrameMeter.shared.dropped
            let turn = await measured { doubleClick(wheel) }.turn
            record("mapReturn", turn)
            print("[kore-bench] map return dropped \(FrameMeter.shared.dropped - missed)")
            await settle()
        }
        let sampler = Self.startSample(seconds: 3)
        await mapSteps(wheel, nil, (0..<90).map { (CGSize(width: $0 % 20 < 10 ? 16 : -16, height: 0), false) }, at: middle)
        Self.printMain(await Self.finish(sampler), label: "map pan", minimum: 5)
        session.closeActiveTab(); await settle()

        guard let note = Self.markdown(in: store.vault.root).filter({ !$0.path.hasPrefix("Media/") }).sorted(by: { $0.size > $1.size }).dropFirst().first?.path else { return }
        session.newTab(.note(note)); await settle()
        await typing(note, keystroke: "aloneKeystroke", save: "aloneSaveBlock")
        session.closeActiveTab(); await settle()
        session.newTab(.graph); await settle()
        session.split(.right, route: .note(note)); await settle()
        await typing(note, keystroke: "besideMapKeystroke", save: "besideMapSaveBlock")
        session.closeActiveTab(); await settle()
    }

    private mutating func mapSteps(_ wheel: ScrollWheel.WheelView, _ metric: String?, _ steps: [(delta: CGSize, zooms: Bool)], at point: CGPoint) async {
        var frames: [Double] = []
        for step in steps {
            let start = CACurrentMediaTime()
            wheel.action?(step.delta, point, step.zooms)
            await nextFrame()
            frames.append((CACurrentMediaTime() - start) * 1000)
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let metric else { return }
        record(metric + "Frame", Self.median(frames))
        record(metric + "FrameP95", Self.percentile(frames, 0.95))
    }

    /// Through the app's queue, so the click is its current event.
    private func doubleClick(_ view: NSView) {
        let place = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for count in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    /// Agent ink after an agent wrote 130 times in a note of 420 KB, 110 MB of
    /// texts: read again as at launch, one write more, and what a backup brings.
    private mutating func ink() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kore-bench-ink-\(UUID().uuidString)")
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var note = (0..<6000).map { "- Line \($0) of a list an agent keeps adding to, about 70 bytes long" }.joined(separator: "\n")
        func write(_ index: Int) -> AgentWrite {
            let before = note
            note += "\n- Added \(index)"
            return AgentWrite(path: "Long.md", agent: "claude-code", why: nil, atMs: nowMs - Int64(200 - index) * 60_000, seq: index, before: before, after: note)
        }
        let week = (0..<130).map(write), more = (130..<135).map(write)
        let ink = AgentInk.shared
        ink.open(folder)
        ink.record(week)
        for _ in 0..<3 {
            ink.open(folder.appending(path: "other"))
            await settle()
            record("inkOpenBlock", await longestBlock(for: 10) { ink.open(folder) })
        }
        for write in more { record("inkWriteBlock", await longestBlock(for: 4) { ink.record([write]) }) }
        record("inkHistoryBlock", await longestBlock(for: 20) { ink.setHistory(week, ownerMs: 0) })
        ink.open(store.vault.root)
    }

    /// Scrolling a note and typing over it in quick open: first with no
    /// accessibility client, then once the window's tree was asked for, then
    /// with a client that asks every second, as a launcher or a screen reader
    /// does. `…Main` is the main thread's own processor time.
    private mutating func reading() async {
        guard FileManager.default.fileExists(atPath: store.vault.url(for: "Long/Harbour log.md").path) else { return }
        if UserDefaults.standard.bool(forKey: "KoreBenchProfile") { return await profileReading() }
        let walk = { @MainActor [window] in
            let t0 = CACurrentMediaTime(), count = window.contentView.map { Self.nodes(in: $0) } ?? 0
            print("[kore-bench] tree of \(count) nodes walked in \(((CACurrentMediaTime() - t0) * 1000).rounded()) ms")
        }
        for state in ["Clean", "TreeOn", "TreeAsked"] {
            if state != "Clean" { walk(); await settle() }
            let asking = state == "TreeAsked" ? Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated(walk) } : nil
            defer { asking?.invalidate() }
            if state != "TreeOn" { await scrollRightAfter(state) }
            for (name, path) in [("short", "Long/Short note.md"), ("long", "Long/Harbour log.md")] {
                for open in [false, true] {
                    session.backlinksOpen = open
                    _ = await timeToShow(snippet(of: path)) { session.go(.note(path)) }
                    await settle()
                    let label = "\(name)\(open ? "BacklinksOpen" : "")\(state)"
                    await readThrough(label)
                    guard !open else { continue }
                    await typeInQuickOpen(label)
                }
            }
        }
    }

    private mutating func quickOpen() async {
        let profiled = UserDefaults.standard.bool(forKey: "KoreBenchProfile")
        for (name, path) in [("short", "Long/Short note.md"), ("long", "Long/Harbour log.md")] where FileManager.default.fileExists(atPath: store.vault.url(for: path).path) {
            _ = await timeToShow(snippet(of: path)) { session.go(.note(path)) }
            await settle()
            let sampler = profiled ? Self.startSample(seconds: 8) : nil
            if profiled { try? await Task.sleep(for: .milliseconds(800)) }
            for _ in 0..<(profiled ? 2 : 5) { await typeInQuickOpen(name) }
            if let sampler { Self.printMain(await Self.finish(sampler), label: "quick open typed over \(name)", minimum: 5) }
        }
    }

    /// Another app writes in the vault while a hub note is open and nobody
    /// touches Kore: 200 new notes 50 ms apart, ten more 3 s apart, twenty a
    /// second apart with other tabs kept, then a change to the open note. `outsideIdle…` is the same page left alone.
    private mutating func outsideWrites() async {
        let hub = "Hub/Lantern.md"
        let file = store.vault.url(for: hub), folder = store.vault.url(for: "Outside")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return print("[kore-bench] outside: no \(hub), run ci/seed-hub-note.py") }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The next run starts from the same vault: these two are this bench's own.
        defer {
            do {
                try text.write(to: file, atomically: true, encoding: .utf8)
                try FileManager.default.removeItem(at: folder)
            } catch { print("[kore-bench] outside: the vault stays changed, \(error.localizedDescription)") }
        }
        _ = await timeToShow(snippet(of: hub)) { session.go(.note(hub)) }
        await settle()
        try? await Task.sleep(for: .seconds(3))
        await outside("Idle") { try? await Task.sleep(for: .seconds(5)) }
        let profiled = UserDefaults.standard.bool(forKey: "KoreBenchProfile")
        let sampler = profiled ? Self.startSample(seconds: 12) : nil
        if profiled { try? await Task.sleep(for: .milliseconds(800)) }
        await outside("Burst") {
            await Self.writeElsewhere(200, named: "Burst", in: folder, every: 0.05)
            try? await Task.sleep(for: .seconds(3))
        }
        if let sampler { Self.printMain(await Self.finish(sampler), label: "notes written by another app", minimum: 5) }
        await outside("Single") { await Self.writeElsewhere(10, named: "Single", in: folder, every: 3) }
        // The same with pages kept behind the note, at an agent's own pace:
        // each tab out of sight hears the change too.
        let front = session.tabs[session.active].id
        for page in [.allNotes, .tasks] + (collectionKey.map { [.type($0)] } ?? []) as [MacRoute] {
            session.newTab(page)
            await settle()
        }
        session.select(front)
        await settle()
        await outside("Tabs") { await Self.writeElsewhere(20, named: "Tabs", in: folder, every: 1) }
        let added = "Written elsewhere."
        let t0 = CACurrentMediaTime()
        await Self.shell(#"printf '\n%s\n' "$2" >> "$1""#, [file.path, added])
        while !visibleTextViews().contains(where: { $0.string.contains(added) }), CACurrentMediaTime() - t0 < 10 { await nextFrame() }
        record("outsideOpenNoteShows", (CACurrentMediaTime() - t0) * 1000)
    }

    private mutating func outside(_ label: String, _ writes: () async -> Void) async {
        let watch = StallWatch(), revision = store.revision
        await writes()
        let spent = watch.stop()
        record("outside\(label)Stalls", Double(watch.stalls))
        record("outside\(label)Longest", watch.longest)
        record("outside\(label)Main", spent.main)
        record("outside\(label)Revisions", Double(store.revision - revision))
    }

    /// Notes that link to the hub, `seconds` apart.
    private static func writeElsewhere(_ count: Int, named name: String, in folder: URL, every seconds: Double) async {
        await shell(#"i=0; while [ $i -lt $3 ]; do i=$((i+1)); printf '# %s %s\n\nThe lantern was lit, see [[Lantern]].\n' "$2" $i > "$1/$2 $i.md"; sleep $4; done"#,
                    [folder.path, name, String(count), String(seconds)])
    }

    /// Runs `script` in a process of its own: macOS marks what this app writes, and the watcher skips it.
    private static func shell(_ script: String, _ arguments: [String]) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh"] + arguments
        guard (try? process.run()) != nil else { return print("[kore-bench] outside: /bin/sh did not start") }
        await Task.detached { process.waitUntilExit() }.value
    }

    /// Where quick open's typing and a wheeled cards page spend the main
    /// thread, under `sample`: their times in such a run are not to be read.
    private mutating func profileReading() async {
        let layout = UserDefaults.standard.string(forKey: "kore.mac.notesLayout")
        defer { UserDefaults.standard.set(layout, forKey: "kore.mac.notesLayout") }
        UserDefaults.standard.set("cards", forKey: "kore.mac.notesLayout")
        session.go(.note("Long/Harbour log.md"))
        await settle()
        let typing = Self.startSample(seconds: 6)
        try? await Task.sleep(for: .milliseconds(800))
        for _ in 0..<2 { await typeInQuickOpen("profiled") }
        Self.printMain(await Self.finish(typing), label: "quick open typed", minimum: 10)
        session.go(.allNotes)
        await settle()
        let scrolling = Self.startSample(seconds: 9)
        try? await Task.sleep(for: .milliseconds(800))
        await wheeling("profiled")
        Self.printMain(await Self.finish(scrolling), label: "all notes as cards, wheeled", minimum: 10)
    }

    /// A page scrolled the moment it is asked for, twice each: built, then
    /// kept. `…Stall` is the milliseconds a second spent in main-thread turns
    /// too long for a frame to wait for (`MainThreadWatch`), `…Main` all of its work.
    private mutating func scrollRightAfter(_ state: String) async {
        let layout = UserDefaults.standard.string(forKey: "kore.mac.notesLayout")
        defer { UserDefaults.standard.set(layout, forKey: "kore.mac.notesLayout") }
        let long = "Long/Harbour log.md", session = session
        session.go(.note(long))
        await settle()
        await scrolling("noteAtRest\(state)") {}
        await wheeling("note\(state)")
        for (name, value) in [("Cards", "cards"), ("List", "list")] {
            UserDefaults.standard.set(value, forKey: "kore.mac.notesLayout")
            await settle()
            for visit in ["First", "Again"] {
                await scrolling("allNotes\(name)\(visit)\(state)") { session.go(.allNotes) }
                if visit == "Again" { await wheeling("allNotes\(name)\(state)") }
                await scrolling("noteAfter\(name)\(visit)\(state)") { session.go(.note(long)) }
            }
        }
        if let collectionKey {
            for visit in ["First", "Again"] {
                await scrolling("type\(visit)\(state)") { session.go(.type(collectionKey)) }
                if visit == "Again" { await wheeling("type\(state)") }
                await scrolling("noteAfterType\(visit)\(state)") { session.go(.note(long)) }
            }
        }
        UserDefaults.standard.set("cards", forKey: "kore.mac.notesLayout")
        let note = session.tabs[session.active].id
        session.newTab(.allNotes)
        let cards = session.tabs[session.active].id
        await settle()
        for _ in 0..<2 {
            await scrolling("tabToNote\(state)") { session.select(note) }
            await scrolling("tabToCards\(state)") { session.select(cards) }
        }
        session.close(cards)
        session.select(note)
        await settle()
        await pointing(state)
    }

    /// All notes as cards and every open task, each in a new tab for each
    /// round so no page is kept from the one before.
    private mutating func lists() async {
        let defaults = UserDefaults.standard
        let kept = ["kore.mac.notesLayout", "kore.mac.tasksView", "kore.mac.tasksLayout"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in kept { defaults.set(value, forKey: key) } }
        defaults.set("cards", forKey: "kore.mac.notesLayout")
        defaults.set(TaskView.all.rawValue, forKey: "kore.mac.tasksView")
        defaults.set("list", forKey: "kore.mac.tasksLayout")
        if defaults.bool(forKey: "KoreBenchProfile") {
            for (name, route) in [("cards", MacRoute.allNotes), ("tasks", .tasks)] { await sweep(name, route, profiled: true) }
            return
        }
        await sweep("cards", .allNotes)
        // The rows AppKit draws, to compare with.
        defaults.set("list", forKey: "kore.mac.notesLayout")
        await sweep("notes", .allNotes)
        await sweep("tasks", .tasks)
    }

    /// Three seconds down rows never shown, then the same way back up: 40 pt
    /// every 8 ms, a quick scroll of the hand.
    private mutating func sweep(_ label: String, _ route: MacRoute, profiled: Bool = false) async {
        session.newTab(route)
        let tab = session.tabs[session.active].id
        // The looks of the cards further down are read by now, as in real use.
        try? await Task.sleep(for: .seconds(5))
        defer { session.close(tab) }
        for (way, step) in [("New", 40.0), ("Seen", -40.0)] {
            guard let scroll = Self.longest(in: window) else { return }
            let clip = scroll.contentView, from = clip.bounds.minY
            let sampler = profiled ? Self.startSample(seconds: 5) : nil
            if profiled { try? await Task.sleep(for: .milliseconds(800)) }
            let watch = StallWatch()
            var steps = 0
            while watch.seconds < 3 {
                try? await Task.sleep(for: .milliseconds(8))
                let end = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(end, max(0, clip.bounds.minY + step))))
                scroll.reflectScrolledClipView(clip)
                steps += 1
            }
            let travelled = abs(clip.bounds.minY - from), spent = watch.stop()
            // The way is not the same for a slow page and a fast one: the cost
            // of a screenful (1,000 pt) is what compares them.
            if travelled > 0 {
                record("\(label)\(way)", spent, steps: steps)
                record("\(label)\(way)MainPerScreen", spent.main * watch.seconds / travelled * 1000)
                record("\(label)\(way)Stalls", Double(watch.stalls))
                record("\(label)\(way)Longest", watch.longest)
            }
            print("[kore-bench] \(label)\(way): moved \(Int(travelled)) pt")
            if let sampler { Self.printMain(await Self.finish(sampler), label: "\(label) \(way)", minimum: 8) }
            await settle()
        }
    }

    /// A long note scrolled as a trackpad does it, between the two
    /// notifications AppKit posts around a gesture: down lines never shown,
    /// then the same way back up, 40 pt every 8 ms. `…Main` is the main
    /// thread's own milliseconds a step, `…Over` the steps in a hundred that
    /// took more than a frame at 120 Hz.
    private mutating func liveScroll() async {
        let long = "Long/Harbour log.md"
        guard FileManager.default.fileExists(atPath: store.vault.url(for: long).path) else { return }
        for _ in 0..<3 {
            session.newTab(.note(long))
            let tab = session.tabs[session.active].id
            await settle()
            defer { session.close(tab) }
            guard let text = visibleTextViews().first as? MacNoteTextView, let scroll = text.enclosingScrollView else { return }
            let clip = scroll.contentView, center = NotificationCenter.default
            for (way, step) in [("Down", 40.0), ("Up", -40.0)] {
                let from = clip.bounds.minY
                var spent: [Double] = []
                center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
                while spent.count < 400 {
                    let end = max(0, text.frame.height - clip.bounds.height)
                    let to = min(end, max(0, clip.bounds.minY + step))
                    guard abs(to - clip.bounds.minY) > 0.5 else { break }
                    let cpu = Self.mainSeconds()
                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: to))
                    scroll.reflectScrolledClipView(clip)
                    center.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
                    try? await Task.sleep(for: .milliseconds(8))
                    spent.append((Self.mainSeconds() - cpu) * 1000)
                }
                center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
                // No number for a page that stayed still: it would read as a fast one.
                if !spent.isEmpty {
                    record("liveScroll\(way)Main", spent.reduce(0, +) / Double(spent.count))
                    record("liveScroll\(way)MainP95", Self.percentile(spent, 0.95))
                    record("liveScroll\(way)Over", Double(spent.count { $0 > 1000.0 / 120 }) * 100 / Double(spent.count))
                }
                print("[kore-bench] liveScroll\(way): moved \(Int(abs(clip.bounds.minY - from))) pt in \(spent.count) steps, outline follows: \(text.onReadingOffset != nil)")
                await settle()
            }
            await pointing("LongNote")
        }
    }

    /// `action`, then two seconds of the front page scrolled down and up.
    private mutating func scrolling(_ label: String, after action: () -> Void) async {
        let watch = StallWatch(), window = window
        action()
        var steps = 0
        while watch.seconds < 2 {
            try? await Task.sleep(for: .milliseconds(8))
            guard let scroll = Self.longest(in: window) else { continue }
            let clip = scroll.contentView, end = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            let to = clip.bounds.minY + (steps / 40 % 2 == 0 ? 60 : -60)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(end, max(0, to))))
            scroll.reflectScrolledClipView(clip)
            steps += 1
        }
        record(label, watch.stop(), steps: steps)
        await settle()
    }

    /// Two seconds of wheel events sent to the window as the system sends
    /// them: with the pointer resting on the page, where rows pass under it,
    /// and with it in the screen's corner.
    private mutating func wheeling(_ label: String) async {
        guard let page = Self.longest(in: window)?.contentView, let top = NSScreen.screens.first?.frame.maxY else { return }
        let middle = window.convertPoint(toScreen: page.convert(NSPoint(x: page.bounds.midX, y: page.bounds.midY), to: nil))
        let onPage = CGPoint(x: middle.x, y: top - middle.y)
        let held = UserDefaults.standard.object(forKey: "KoreLiveScrollHold")
        defer { UserDefaults.standard.set(held, forKey: "KoreLiveScrollHold") }
        // "Held": the same with hover and hit tests waiting for the scroll to end (LiveScroll).
        for (name, pointer, holds) in [("PointerOn", onPage, false), ("PointerHeld", onPage, true), ("PointerAway", CGPoint(x: 1, y: top - 1), false)] {
            UserDefaults.standard.set(holds, forKey: "KoreLiveScrollHold")
            CGWarpMouseCursorPosition(pointer)
            await settle()
            // Said with the times: a hover that never lit or a hold that never
            // took would read as a fast one.
            var steps = 0, travelled = 0.0, answered = 0, last = page.bounds.minY
            let lit = Tally()
            for sensor in Self.all(PointerSense.Sensor.self, in: window.contentView) {
                let told = sensor.change
                sensor.change = { told?($0); lit.count += 1 }
            }
            let watch = StallWatch()
            while watch.seconds < 2 {
                try? await Task.sleep(for: .milliseconds(8))
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: steps / 40 % 2 == 0 ? -60 : 60, wheel2: 0, wheel3: 0) else { continue }
                wheel.location = onPage
                // 51 has no public name: the window AppKit takes the event for.
                for field in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue: 51)].compactMap(\.self) {
                    wheel.setIntegerValueField(field, value: Int64(window.windowNumber))
                }
                guard let event = NSEvent(cgEvent: wheel), event.window === window else {
                    print("[kore-bench] \(label): the wheel event has no window"); break
                }
                window.sendEvent(event)
                steps += 1
                travelled += abs(page.bounds.minY - last)
                last = page.bounds.minY
                if steps % 20 == 0, let content = window.contentView, content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) === page.documentView { answered += 1 }
            }
            let spent = watch.stop()
            // No number for a page that stayed still: it would read as a fast one.
            if travelled > 0 { record("\(label)Wheel\(name)", spent, steps: steps) }
            print("[kore-bench] \(label)Wheel\(name): moved \(Int(travelled)) pt, hover changed \(lit.count) times, the scroll view answered \(answered) of \(steps / 20), active \(NSApp.isActive), pointer at \(NSEvent.mouseLocation)")
        }
        await settle()
    }

    private mutating func record(_ label: String, _ spent: (stall: Double, main: Double), steps: Int) {
        record("\(label)Stall", spent.stall)
        record("\(label)Main", spent.main)
        print("[kore-bench] \(label): \(steps) steps")
    }

    private final class Tally { var count = 0 }

    /// The tallest scroll view on screen: the page's own.
    private static func longest(in window: NSWindow) -> NSScrollView? {
        all(NSScrollView.self, in: window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor }
            .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// The main thread from now until `stop`, in milliseconds a second: turns
    /// over `SpeedRecorder.stall`, and all of its own processor time.
    @MainActor private final class StallWatch {
        private let start = CACurrentMediaTime(), cpu = Bench.mainSeconds(), told = MainThreadWatch.shared.onStretch
        private var stalled = 0.0
        /// The turns over `SpeedRecorder.stall`, and the longest turn of all.
        private(set) var stalls = 0, longest = 0.0

        init() {
            MainThreadWatch.shared.onStretch = { [weak self, told] at, ms in
                told?(at, ms)
                guard let self else { return }
                longest = max(longest, ms)
                if ms > SpeedRecorder.stall { stalled += ms; stalls += 1 }
            }
        }

        var seconds: Double { CACurrentMediaTime() - start }

        func stop() -> (stall: Double, main: Double) {
            MainThreadWatch.shared.onStretch = told
            return (stalled / seconds, (Bench.mainSeconds() - cpu) * 1000 / seconds)
        }
    }

    /// The pointer drawn over the note's lines: the main thread's work for one move.
    private mutating func pointing(_ state: String) async {
        guard let text = visibleTextViews().first as? MacNoteTextView else { return }
        let shown = text.visibleRect, cpu = Self.mainSeconds()
        let moves = 200
        for step in 0..<moves {
            let place = NSPoint(x: shown.midX + CGFloat(step % 50) * 3, y: shown.minY + 40 + CGFloat(step) / CGFloat(moves) * (shown.height - 80))
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: text.convert(place, to: nil), modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            text.mouseMoved(with: event)
            await nextFrame()
        }
        record("pointerMove\(state)Main", (Self.mainSeconds() - cpu) * 1000 / Double(moves))
    }

    private static func nodes(in element: Any, depth: Int = 0) -> Int {
        guard depth < 60, let node = element as? NSAccessibilityProtocol else { return 0 }
        _ = (node.accessibilityRole(), node.accessibilityLabel(), node.accessibilityFrame(), node.accessibilityValue())
        var children = node.accessibilityChildren() ?? []
        if children.isEmpty, let view = element as? NSView { children = view.subviews }
        return 1 + children.reduce(0) { $0 + nodes(in: $1, depth: depth + 1) }
    }

    /// Top to bottom and back, 120 pt a step.
    private mutating func readThrough(_ label: String) async {
        guard let text = visibleTextViews().first as? MacNoteTextView, let scroll = text.enclosingScrollView else { return }
        let clip = scroll.contentView, told = text.onColumnWidth
        var columns = 0, heights = 0, height = text.frame.height
        text.onColumnWidth = { width in columns += 1; told?(width) }
        defer { text.onColumnWidth = told }
        for down in [true, false] {
            var frames: [Double] = []
            let cpu = Self.mainSeconds()
            while frames.count < 400 {
                let end = max(0, text.frame.height - clip.bounds.height), from = clip.bounds.minY
                let to = min(end, max(0, from + (down ? 120 : -120)))
                guard abs(to - from) > 0.5 else { break }
                let t0 = CACurrentMediaTime()
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: to))
                scroll.reflectScrolledClipView(clip)
                await nextFrame()
                frames.append((CACurrentMediaTime() - t0) * 1000)
                try? await Task.sleep(for: .milliseconds(8))
                if abs(text.frame.height - height) > 0.5 { heights += 1; height = text.frame.height }
            }
            record("\(label)ScrollP95", Self.percentile(frames, 0.95))
            record("\(label)ScrollMain", (Self.mainSeconds() - cpu) * 1000 / Double(max(1, frames.count)))
            print("[kore-bench] \(label) \(down ? "down" : "up"): \(frames.count) steps, \(columns) column layouts, \(heights) new heights")
        }
    }

    /// Eight letters typed in quick open's own field, as the keyboard does.
    private mutating func typeInQuickOpen(_ label: String) async {
        session.showsQuickOpen = true
        await settle()
        guard let editor = window.firstResponder as? NSTextView, !(editor is MacNoteTextView) else {
            print("[kore-bench] \(label): quick open's field has no keyboard"); session.showsQuickOpen = false; return
        }
        var keys: [Double] = []
        let cpu = Self.mainSeconds(), typing = StallWatch()
        for letter in "harbour " {
            let t0 = CACurrentMediaTime()
            editor.insertText(String(letter), replacementRange: editor.selectedRange())
            await nextFrame()
            keys.append((CACurrentMediaTime() - t0) * 1000)
            try? await Task.sleep(for: .milliseconds(120))
        }
        record("\(label)QuickKey", Self.median(keys))
        record("\(label)QuickKeyP95", Self.percentile(keys, 0.95))
        record("\(label)QuickKeyMain", (Self.mainSeconds() - cpu) * 1000 / Double(keys.count))
        // What waits for the typing to rest stops the main thread too.
        try? await Task.sleep(for: .milliseconds(500))
        _ = typing.stop()
        record("\(label)QuickTypingStalls", Double(typing.stalls))
        record("\(label)QuickTypingLongest", typing.longest)
        let stepping = StallWatch()
        for _ in 0..<5 {
            editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
            try? await Task.sleep(for: .milliseconds(150))
        }
        _ = stepping.stop()
        record("\(label)QuickArrowsStalls", Double(stepping.stalls))
        record("\(label)QuickArrowsLongest", stepping.longest)
        session.showsQuickOpen = false
        await settle()
    }

    fileprivate static func mainSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    /// ⌘K opened on a word: its own `search_results`, to the frame that has them.
    private mutating func quickSearch(_ metric: String) async {
        func last() -> Double? { Perf.shared.samples.last { $0.name == "search_results" }?.ms }
        let before = last()
        session.quickOpenSeed = "design"
        session.showsQuickOpen = true
        var waited = 0
        while last() == before, waited < 10_000 { try? await Task.sleep(for: .milliseconds(5)); waited += 5 }
        if let ms = last(), ms != before { record(metric, ms) }
        session.showsQuickOpen = false
        await settle()
    }

    /// Where the main thread's time goes in the save after a burst of typing.
    private func profileSave(_ path: String, label: String) async {
        let snippet = snippet(of: path)
        guard let text = visibleTextViews().first(where: { $0.string.contains(snippet) }) else { return }
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (text.string as NSString).range(of: snippet).location, length: 0))
        for character in "saved " {
            text.insertText(String(character), replacementRange: text.selectedRange())
            try? await Task.sleep(for: .milliseconds(60))
        }
        Self.printMain(await Self.sample(seconds: 3), label: label)
    }

    /// Long note scroll with the caret in it: three passes of 30 steps of
    /// 120 pt, down then up; each pass's 95th percentile frame.
    private mutating func noteScroll(_ path: String) async {
        let snippet = snippet(of: path)
        _ = await timeToShow(snippet) { session.go(.note(path)) }
        await settle()
        guard let text = visibleTextViews().first(where: { $0.string.contains(snippet) }), let scroll = text.enclosingScrollView else { return }
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (text.string as NSString).range(of: snippet).location, length: 0))
        await scrollPasses(scroll, metric: "noteScrollFrame", step: 120, turn: true)
    }

    /// All notes, the 5,000-row list: Kore Native's heaviest scroll (Tauri's
    /// daily stream has no twin here yet).
    private mutating func listScroll() async {
        session.go(.allNotes)
        try? await Task.sleep(for: .seconds(2))
        let scrolls = Self.all(NSScrollView.self, in: window.contentView).filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor }
        guard let scroll = scrolls.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        await scrollPasses(scroll, metric: "listScrollFrame", step: 400, turn: false)
    }

    /// Settings scrolled on its longest pages, over the blurred window (Mario
    /// 2026-12-17: "quando sono in settings e scrollo c'è un lag pazzesco"):
    /// each step's time to the drawn frame, then where the main thread goes.
    private mutating func settingsScroll() async {
        session.showsSettings = true
        for page in [SettingsSheet.Page.appearance, .agents, .sync] {
            UserDefaults.standard.set(page.rawValue, forKey: SettingsSheet.pageKey)
            try? await Task.sleep(for: .seconds(1.5))
            let scrolls = Self.all(NSScrollView.self, in: window.contentView).filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor }
            guard let scroll = scrolls.last(where: { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 200 }) else {
                print("[kore-bench] settings \(page.rawValue): no scroll found")
                continue
            }
            await scrollPasses(scroll, metric: "settingsScrollFrame", step: 60, turn: true)
            let sampler = Self.startSample(seconds: 3)
            let clip = scroll.contentView
            for step in 0..<60 {
                let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
                let y = step % 20 < 10 ? clip.bounds.minY + 60 : clip.bounds.minY - 60
                clip.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, y))))
                scroll.reflectScrolledClipView(clip)
                await nextFrame()
                try? await Task.sleep(for: .milliseconds(30))
            }
            Self.printMain(await Self.finish(sampler), label: "settings scroll \(page.rawValue)", minimum: 3)
        }
        session.showsSettings = false
        try? await Task.sleep(for: .seconds(1))
    }

    /// The key actions Mario feels, each nine times: the time from asking to
    /// the drawn frame (`action.<name>`), and the longest main-thread turn
    /// while it settles, its animation included (`turn.<name>`). A turn over
    /// 8.3 ms is a frame missed at 120 Hz. ci/frame-budgets.json holds the
    /// ceilings, which only ever go down.
    private mutating func actions() async {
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
            session.close(session.tabs[session.active].id)
        }
        if let accent { UserDefaults.standard.set(accent, forKey: MacAppearance.accentKey) } else { UserDefaults.standard.removeObject(forKey: MacAppearance.accentKey) }
        MacAppearance.accentChanged()
        await settle()
    }

    /// How fast this runner is right now: a fixed SwiftUI page (150 rows)
    /// laid out and drawn into a bitmap off screen, the kind of work every
    /// key action is made of. Runners differ by up to 60% and the gate
    /// scales its ceilings by this (ci/frame-gate.mjs), so a slow machine
    /// does not read as Kore getting slower, nor a fast one hide a slowdown.
    private func reference() -> Double {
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
    private struct Motion {
        let ms, turn, lost: Double
        let settled: Double?
    }

    /// `action` to its drawn frame, then the longest run-loop turn of the
    /// main thread over the next 700 ms (a spring settles in 400).
    private func measured(_ action: () -> Void, panel: Bool = false) async -> Motion {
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

    private static func isClose(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.minX - other.minX) < 0.5 && abs(one.maxX - other.maxX) < 0.5
    }

    private mutating func scrollPasses(_ scroll: NSScrollView, metric: String, step: CGFloat, turn: Bool) async {
        let clip = scroll.contentView
        for pass in 0..<3 {
            var frames: [Double] = []
            let delta = turn && pass % 2 == 1 ? -step : step
            for _ in 0..<30 {
                let t0 = CACurrentMediaTime()
                let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(maxY, max(0, clip.bounds.minY + delta))))
                scroll.reflectScrolledClipView(clip)
                await nextFrame()
                frames.append((CACurrentMediaTime() - t0) * 1000)
                try? await Task.sleep(for: .milliseconds(40))
            }
            record(metric, Self.percentile(frames, 0.95))
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    /// The sections of a project's page, folded and opened: its properties,
    /// then its backlinks, days that name it eight times each (ci/seed-media.py).
    private mutating func folds() async {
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

    /// Where those folds spend the main thread, under `sample`.
    private func profileFolds(_ folds: [(String, () -> Void)]) async {
        guard UserDefaults.standard.bool(forKey: "KoreBenchProfile") else { return }
        for pair in stride(from: 0, to: folds.count, by: 2) {
            let sampler = Self.startSample(seconds: 5)
            try? await Task.sleep(for: .milliseconds(800))
            for _ in 0..<4 {
                for (_, step) in folds[pair..<(pair + 2)] { step(); try? await Task.sleep(for: .milliseconds(500)) }
            }
            Self.printMain(await Self.finish(sampler), label: "fold " + folds[pair].0, minimum: 4)
        }
    }

    /// Notes heavy with pictures (ci/seed-media.py, shaped like Mario's
    /// saved X posts): a day of posts with 8 to 11 pictures each. Each open,
    /// the longest main-thread turn while its pictures arrive, and the scroll.
    private mutating func media() async {
        let day = "Media/X day.md"
        guard FileManager.default.fileExists(atPath: store.vault.url(for: day).path) else { return }
        let away = Self.markdown(in: store.vault.root).first { $0.path.hasPrefix("Knowledge/") }?.path ?? day
        for _ in 0..<3 {
            record("mediaNoteOpen", await timeToShow(snippet(of: day)) { session.go(.note(day)) })
            record("mediaNoteSettle", await longestBlock(for: 3))
            _ = await timeToShow(snippet(of: away)) { session.go(.note(away)) }
            await settle()
        }
        _ = await timeToShow(snippet(of: day)) { session.go(.note(day)) }
        await settle()
        if let text = visibleTextViews().first(where: { $0.string.contains(snippet(of: day)) }), let scroll = text.enclosingScrollView {
            let sampler = Self.startSample(seconds: 4)
            await scrollPasses(scroll, metric: "mediaNoteScrollFrame", step: 120, turn: true)
            Self.printMain(await Self.finish(sampler), label: "media note scroll")
        }
    }

    /// A note 150 posts link to: its open, its backlinks folded then opened,
    /// the scroll over them and the keys above them. `profiled` also prints
    /// where opening them, the scroll, the keys and the rest after them spend their time.
    private mutating func hub(profiled: Bool = false) async {
        let hub = "Media/X posts.md"
        guard FileManager.default.fileExists(atPath: store.vault.url(for: hub).path) else { return }
        let away = Self.markdown(in: store.vault.root).first { $0.path.hasPrefix("Knowledge/") }?.path ?? hub
        // Attaching the sampler holds the process for a moment: it goes first.
        func start(_ seconds: Int) async -> (Process, URL)? {
            guard profiled else { return nil }
            let sampler = Self.startSample(seconds: seconds)
            try? await Task.sleep(for: .milliseconds(800))
            return sampler
        }
        func finish(_ sampler: (Process, URL)?, _ label: String) async {
            if let sampler { Self.printMain(await Self.finish(sampler), label: label, minimum: 10) }
        }
        session.backlinksOpen = false
        for _ in 0..<3 {
            record("backlinkHubOpen", await timeToShow(snippet(of: hub)) { session.go(.note(hub)) })
            record("backlinkHubSettle", await longestBlock(for: 3))
            _ = await timeToShow(snippet(of: away)) { session.go(.note(away)) }
            await settle()
        }
        _ = await timeToShow(snippet(of: hub)) { session.go(.note(hub)) }
        await settle()
        let expanded = await start(11)
        for _ in 0..<3 {
            session.backlinksOpen = false
            await settle()
            let t0 = CACurrentMediaTime()
            let bodies = IncomingBacklinks.bodies
            PageFold.perform(.foot) { session.backlinksOpen = true }
            await Task.yield()
            let t1 = CACurrentMediaTime()
            window.contentView?.layoutSubtreeIfNeeded()
            let t2 = CACurrentMediaTime()
            window.displayIfNeeded()
            CATransaction.flush()
            let t3 = CACurrentMediaTime()
            record("backlinksExpand", (t3 - t0) * 1000)
            // Where the turn goes: SwiftUI's update before layout, layout, drawing.
            record("backlinksExpandUpdate", (t1 - t0) * 1000)
            record("backlinksExpandLayout", (t2 - t1) * 1000)
            record("backlinksExpandDraw", (t3 - t2) * 1000)
            record("backlinksExpandBodies", Double(IncomingBacklinks.bodies - bodies))
            record("backlinksExpandSettle", await longestBlock(for: 1))
        }
        await finish(expanded, "backlinks expand")
        if let text = visibleTextViews().first(where: { $0.string.contains(snippet(of: hub)) }), let scroll = text.enclosingScrollView {
            let scrolled = await start(6)
            await scrollPasses(scroll, metric: "backlinkHubScrollFrame", step: 120, turn: true)
            await finish(scrolled, "hub scroll")
            let typed = "abc"
            window.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
            var keys: [Double] = []
            let updates = EditorUpdates.count
            let pressed = await start(3)
            for _ in 0..<4 {
                for character in typed {
                    let t = CACurrentMediaTime()
                    text.insertText(String(character), replacementRange: text.selectedRange())
                    await nextFrame()
                    keys.append((CACurrentMediaTime() - t) * 1000)
                    try? await Task.sleep(for: .milliseconds(90))
                }
            }
            record("backlinkHubEditorUpdatesPerKey", Double(EditorUpdates.count - updates) / Double(max(1, keys.count)))
            record("backlinkHubKeystroke", Self.median(keys))
            record("backlinkHubKeystrokeP95", Self.percentile(keys, 0.95))
            await finish(pressed, "hub keys")
        }
        session.backlinksOpen = false
        guard profiled else { return }
        await settle()
        await finish(start(5), "hub at rest")
    }

    // MARK: Probes

    /// From `action` to the drawn frame with the note in it: the editor's
    /// "loaded" signal when it builds one, else the next run-loop turn (a
    /// kept tab comes to the front), then the window drawn.
    private func timeToShow(_ snippet: String, _ action: () -> Void) async -> Double {
        final class Seen { var loaded = false }
        let seen = Seen()
        let token = NotificationCenter.default.addObserver(forName: .koreEditorLoaded, object: nil, queue: nil) { _ in seen.loaded = true }
        defer { NotificationCenter.default.removeObserver(token) }
        let t0 = CACurrentMediaTime()
        action()
        // One turn of the run loop: SwiftUI applies the change.
        try? await Task.sleep(for: .milliseconds(1))
        let deadline = t0 + 20
        var checked = CACurrentMediaTime()
        while !seen.loaded, CACurrentMediaTime() < deadline {
            // Already built (a kept tab, the same note): nothing will load.
            if CACurrentMediaTime() - checked > 0.004 {
                checked = CACurrentMediaTime()
                if visibleTextViews().contains(where: { $0.string.contains(snippet) && Self.shown($0) }) { break }
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        split.ready = (CACurrentMediaTime() - t0) * 1000
        await nextFrame()
        return (CACurrentMediaTime() - t0) * 1000
    }

    /// On screen: no ancestor hidden or faded out (a kept tab behind the front one).
    private static func shown(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if v.isHidden || v.alphaValue < 0.01 || (v.layer?.opacity ?? 1) < 0.01 { return false }
            current = v.superview
        }
        return true
    }

    /// Lets pending SwiftUI and AppKit work land, then draws the window and
    /// commits it: the frame the user sees.
    private func nextFrame() async {
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    /// The longest run-loop turn of the main thread in the next `seconds`:
    /// work between waking and sleeping again, the twin of a long task.
    /// `action` runs in them, in a turn of its own.
    private func longestBlock(for seconds: Double, during action: (@MainActor () -> Void)? = nil) async -> Double {
        final class Turns { var start = 0.0; var worst = 0.0 }
        let turns = Turns()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting { turns.start = now } else if turns.start > 0 { turns.worst = max(turns.worst, now - turns.start) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        if let action { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated(action) } }
        try? await Task.sleep(for: .seconds(seconds))
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return turns.worst * 1000
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(1500)) }

    private func visibleTextViews() -> [NSTextView] {
        Self.all(NSTextView.self, in: window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor && $0.window != nil }
    }

    /// The gate's `snippetOf`: the first plain words of the body.
    private func snippet(of path: String) -> String {
        let text = (try? String(contentsOf: store.vault.url(for: path), encoding: .utf8)) ?? ""
        let body = text.replacingOccurrences(of: #"^---\n[\s\S]*?\n---\n"#, with: "", options: .regularExpression)
        let pattern = try! NSRegularExpression(pattern: #"^(?:- )?([A-Z][a-z]+(?: [a-z]+){3})"#, options: .anchorsMatchLines)
        let ns = body as NSString
        guard let match = pattern.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) else { return String(body.prefix(20)) }
        return ns.substring(with: match.range(at: 1))
    }

    // MARK: Helpers

    private static func startSample(seconds: Int) -> (Process, URL) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("kore-sample-\(UUID().uuidString).txt")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(getpid()), String(seconds), "1", "-mayDie", "-file", out.path]
        try? process.run()
        return (process, out)
    }

    private static func finish(_ sampler: (Process, URL)) async -> String {
        let process = sampler.0
        await Task.detached { process.waitUntilExit() }.value
        // Read leniently: `sample` can cut a symbol inside a character, and a
        // strict read of such a file gives nothing.
        guard let data = try? Data(contentsOf: sampler.1) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func sample(seconds: Int) async -> String { await finish(startSample(seconds: seconds)) }

    /// The main thread's call graph, frames seen in 20+ samples: depth,
    /// count and symbol, SwiftUI's own layout plumbing left out so the
    /// frames that are ours (or the leaf doing the work) show.
    private static func printMain(_ text: String, label: String, minimum: Int = 20) {
        print("[kore-sample] ==== \(label)")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // A main thread seen on more than one queue is headed
        // "Main Thread   DispatchQueue_<multiple>", without the queue's name.
        guard let start = lines.firstIndex(where: { $0.contains("com.apple.main-thread") || $0.contains(": Main Thread") }) else { print("[kore-sample] no main thread in \(text.utf8.count) bytes"); return }
        let noise = ["LayoutEngineBox", "UnaryLayout", "LayoutProxy", "_PaddingLayout", "_FlexFrameLayout", "_FrameLayout", "StackLayout",
                     "ViewLayoutEngine", "deduplicated", "protocol witness", "load address", "LayoutEngine.", "closure #1 in closure #1"]
        var shown = 0
        for line in lines[(start + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.contains("Thread_") { break }
            guard let digit = line.firstIndex(where: \.isNumber) else { continue }
            let depth = line.distance(from: line.startIndex, to: digit)
            let rest = line[digit...]
            guard let count = Int(rest.prefix { $0.isNumber }), count >= minimum else { continue }
            let symbol = rest.drop { $0.isNumber || $0 == " " }
            guard !noise.contains(where: { symbol.contains($0) }) else { continue }
            print("[kore-sample] \(depth / 2) \(count) \(symbol.prefix(150))")
            shown += 1
            if shown > (minimum < 20 ? 2_500 : 220) { break }
        }
    }

    private static func all<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    private static func markdown(in root: URL) -> [(path: String, size: Int)] {
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let prefix = root.standardizedFileURL.path + "/"
        var found: [(String, Int)] = []
        for case let url as URL in walker where url.pathExtension == "md" {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.append((String(path.dropFirst(prefix.count)), (try? url.resourceValues(forKeys: Set(keys)).fileSize) ?? 0))
        }
        return found
    }

    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    /// Milliseconds since this process started.
    private static func sinceLaunch() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        let began = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - began) * 1000
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[(sorted.count - 1) / 2]
    }

    static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))]
    }
}
