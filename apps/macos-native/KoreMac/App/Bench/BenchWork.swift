#if KORE_BENCH
import AppKit
import SwiftUI

/// The work timed: typing, scrolling, saves and searches, the Graph, notes
/// heavy with pictures or links.
@MainActor
extension Bench {
    /// Typing at human speed, three bursts: each key's time to the drawn
    /// frame; then the longest main-thread block in the quiet after.
    mutating func typing(_ path: String, keystroke: String, save: String?) async {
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
    mutating func storeWork(profiled: Bool = false) async {
        let files = Self.markdown(in: store.vault.root).filter { !$0.path.hasPrefix("Media/") }.sorted { $0.size > $1.size }
        guard files.count > 260 else { return }
        let note = files[1].path, synced = files[50..<250].map(\.path)
        let before = Set(session.tabs.all.map(\.id))
        defer { for tab in session.tabs.all where !before.contains(tab.id) { session.tabs.close(tab.id) } }
        for route in [MacRoute.allNotes, .tasks, .today] { session.newTab(route); await settle() }
        session.newTab(.note(note)); await settle()
        await typing(note, keystroke: "keptPagesKeystroke", save: "keptPagesSaveBlock")
        if profiled { await profileSave(note, label: "save, kept pages") }
        session.tabs.closeFront(); await settle()
        session.newTab(.tasks); await settle()
        session.split(.right, route: .note(note)); await settle()
        await typing(note, keystroke: "besideTasksKeystroke", save: "besideTasksSaveBlock")
        if profiled { await profileSave(note, label: "save, Tasks beside") }
        session.tabs.closeFront(); await settle()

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

    /// ⌘K opened on a word: its own `search_results`, to the frame that has them.
    mutating func quickSearch(_ metric: String) async {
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

    /// The whole vault's map under the fingers: each step's time to the drawn
    /// frame, the longest turn while it comes back to the whole vault, and a
    /// note typed in beside it, whose every save asks for a new map.
    mutating func map() async {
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
        session.tabs.closeFront(); await settle()

        guard let note = Self.markdown(in: store.vault.root).filter({ !$0.path.hasPrefix("Media/") }).sorted(by: { $0.size > $1.size }).dropFirst().first?.path else { return }
        session.newTab(.note(note)); await settle()
        await typing(note, keystroke: "aloneKeystroke", save: "aloneSaveBlock")
        session.tabs.closeFront(); await settle()
        session.newTab(.graph); await settle()
        session.split(.right, route: .note(note)); await settle()
        await typing(note, keystroke: "besideMapKeystroke", save: "besideMapSaveBlock")
        session.tabs.closeFront(); await settle()
    }

    mutating func mapSteps(_ wheel: ScrollWheel.WheelView, _ metric: String?, _ steps: [(delta: CGSize, zooms: Bool)], at point: CGPoint) async {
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
    func doubleClick(_ view: NSView) {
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
    mutating func ink() async {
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

    /// Long note scroll with the caret in it: three passes of 30 steps of
    /// 120 pt, down then up; each pass's 95th percentile frame.
    mutating func noteScroll(_ path: String) async {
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
    mutating func listScroll() async {
        session.go(.allNotes)
        try? await Task.sleep(for: .seconds(2))
        let scrolls = Self.all(NSScrollView.self, in: window.contentView).filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor }
        guard let scroll = scrolls.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        await scrollPasses(scroll, metric: "listScrollFrame", step: 400, turn: false)
    }

    /// Settings scrolled on its longest pages, over the blurred window (Mario
    /// 2026-12-17: "quando sono in settings e scrollo c'è un lag pazzesco"):
    /// each step's time to the drawn frame, then where the main thread goes.
    mutating func settingsScroll() async {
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

    mutating func scrollPasses(_ scroll: NSScrollView, metric: String, step: CGFloat, turn: Bool) async {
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

    /// Notes heavy with pictures (ci/seed-media.py, shaped like Mario's
    /// saved X posts): a day of posts with 8 to 11 pictures each. Each open,
    /// the longest main-thread turn while its pictures arrive, and the scroll.
    mutating func media() async {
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
    mutating func hub(profiled: Bool = false) async {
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
}
#endif
