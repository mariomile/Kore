import AppKit
import SwiftUI

/// CI and review screenshots: `-KoreSnapshot <dir>` walks Today, All notes,
/// Tasks and one note (`-KoreSnapshotNote <path>`) in light and dark, writes
/// `<mode>-<page>.png` of the window, then quits. Never on in normal use.
extension MacSession {
    func snapshotIfAsked() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-KoreSnapshot"), i + 1 < args.count else { return }
        // Every log line reaches CI even when the runner has to kill the app.
        setvbuf(stdout, nil, _IOLBF, 0)
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let note = args.firstIndex(of: "-KoreSnapshotNote").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        try? await Task.sleep(for: .seconds(2))
        NSApp.activate()
        let window = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
        let visible = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        window?.setFrame(NSRect(x: visible.minX, y: visible.minY, width: min(1280, visible.width), height: min(820, visible.height)), display: true)
        print("[kore-mac] snapshot_window \(window?.windowNumber ?? 0) screen \(visible) frame \(window?.frame ?? .zero)")
        if args.contains("-KorePaneCheck"), let window {
            await MotionDemo.runIfAsked(self, window: window)
            if let note {
                await checkPaneCorners(note: note, window: window, dir: dir, mode: "check")
                await propertyClickCheck(window: window, dir: dir)
            }
            await paneCheck(window, dir: dir)
            exit(0)
        }
        // The Library shelf, hidden until asked for, open on Claude Code's folder.
        SidebarArrangement.shared.change { $0.show(.section(.library)) }
        UserDefaults.standard.set(true, forKey: "kore.mac.library.claude:")
        UserDefaults.standard.set(true, forKey: "kore.mac.library.claude:skills")
        UserDefaults.standard.set(true, forKey: "kore.mac.library.claude:skills/release-notes")
        var pages: [(String, MacRoute)] = [("today", .today), ("all", .allNotes), ("tasks", .tasks), ("graph", .graph), ("chat", .chat)]
        if let note { pages.append(("note", .note(note))) }
        if let folder = store?.notes.first(where: { !$0.folder.isEmpty })?.folder.split(separator: "/").first { pages.append(("folder", .folder(String(folder)))) }
        // A type's collection: its table view, then its board (the CI vault's `project`).
        if store?.type("project") != nil { pages += [("type", .type("project")), ("graph", .graph), ("board", .type("project")), ("calendar", .type("project")), ("timeline", .type("project")), ("grid", .type("project"))] }
        // The boards (the CI vault's Boards/Launch.canvas).
        if FileManager.default.fileExists(atPath: store?.vault.url(for: "Boards/Launch.canvas").path ?? "") {
            pages += [("canvases", .canvases), ("canvas", .canvas("Boards/Launch.canvas"))]
        }
        pages += [("memory", .memory), ("insights", .insights), ("activity", .activity), ("week", .note(IsoWeek(date: .now).path))]
        if FileManager.default.fileExists(atPath: store?.vault.url(for: "Files/Brief.pdf").path ?? "") {
            pages += [("pdf", .file("Files/Brief.pdf")), ("html", .file("Files/Pricing.html"))]
        }
        if FileManager.default.fileExists(atPath: store?.vault.url(for: "Projects.base").path ?? "") {
            pages.append(("base", .base("Projects.base", nil)))
        }
        if Library.read("claude", "skills/release-notes/SKILL.md") != nil {
            pages.append(("library", .library("claude", "skills/release-notes/SKILL.md")))
        }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for (name, route) in pages {
                if ["type", "board", "calendar", "timeline", "grid"].contains(name) {
                    UserDefaults.standard.set(name == "type" ? "all" : name, forKey: "kore.type.activeView.project")
                    // The same page twice keeps its view: leave it so it reads the new one.
                    go(.allNotes)
                    try? await Task.sleep(for: .milliseconds(300))
                }
                go(route)
                if route == .chat, chat.isEmpty, let store {
                    // The demo engine (-KoreDemoChat) answers with no key.
                    chat.send("What's on my plate today?", vault: store.vault) { _ in }
                    try? await Task.sleep(for: .seconds(6))
                }
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-\(name).png")) }
            }
            // The continuous daily layout (Settings > Writing).
            UserDefaults.standard.set(DailyLayoutPref.stream.rawValue, forKey: DailyLayoutPref.key)
            go(.allNotes)
            try? await Task.sleep(for: .milliseconds(400))
            go(.today)
            try? await Task.sleep(for: .milliseconds(1800))
            if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-stream.png")) }
            UserDefaults.standard.set(DailyLayoutPref.page.rawValue, forKey: DailyLayoutPref.key)
            go(.allNotes)
            try? await Task.sleep(for: .milliseconds(400))
            // Daily zoomed out to its month.
            go(.today)
            showsMonth = true
            try? await Task.sleep(for: .milliseconds(1800))
            if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-month.png")) }
            showsMonth = false
            if let note {
                // A split tab: the note beside Tasks, then a launcher under Tasks.
                newTab(.note(note))
                split(.right, route: .tasks)
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-split.png")) }
                // The note picked up by its grip, over the lower half of Tasks.
                if let window, let area = Self.find(PaneArea.self, in: window.contentView),
                   let carried = tabs[active].tree.leaves.first, let under = tabs[active].tree.leaves.last,
                   let box = area.subviews.compactMap({ $0 as? PaneBox }).first(where: { $0.pane == under }) {
                    area.carry(carried, to: box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.height * 0.15), to: nil))
                    try? await Task.sleep(for: .milliseconds(500))
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-split-move.png"))
                    area.drop(carried)
                    // A tab held over the right edge of Tasks: "Open on the right".
                    area.hover(at: area.convert(box.convert(NSPoint(x: box.bounds.width * 0.9, y: box.bounds.midY), to: nil), from: nil))
                    try? await Task.sleep(for: .milliseconds(500))
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-tab-drop.png"))
                    area.hover(at: NSPoint(x: -1, y: -1))
                    // Only the pane area takes a dragged tab: nothing inside a page claims it.
                    let claimants = Self.descendants(of: area).filter { $0 !== area && $0.registeredDraggedTypes.contains(PaneArea.tabType) }
                    print("[kore-mac] tab drop owners inside panes: \(claimants.count)")
                    area.carry(carried, to: .zero)
                    area.drop(carried)
                }
                split(.bottom)
                try? await Task.sleep(for: .milliseconds(1200))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-split-launcher.png")) }
                print("[kore-mac] split panes \(tabs[active].panes.count) sidebar \(tabsInSidebar)")
                closeActiveTab(); closeActiveTab(); closeActiveTab()
                try? await Task.sleep(for: .milliseconds(400))
                if let window { await checkPaneCorners(note: note, window: window, dir: dir, mode: mode) }
            }
            if let note, let store, let subject = AskSubject.note(note, store: store) {
                // "Ask about this note" from the page's ••• menu: Chat in a split on the right.
                newTab(.note(note))
                try? await Task.sleep(for: .milliseconds(600))
                subject.ask(in: self, beside: nil)
                // The new chat beside the note: the note rides as a pill.
                try? await Task.sleep(for: .milliseconds(1200))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-ask-empty.png")) }
                chat.send("Summarize this note", vault: store.vault) { _ in }
                try? await Task.sleep(for: .seconds(5))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-ask.png")) }
                chat.newChat()
                closeActiveTab()
                newTab(.note(note))
                try? await Task.sleep(for: .milliseconds(600))
                // The local graph beside the note, as the ••• menu opens it.
                openToTheRight(.localGraph(note))
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-local-graph.png")) }
                closeActiveTab()
                // Similar notes beside the note, as ••• > Similar notes opens them.
                newTab(.note(note))
                try? await Task.sleep(for: .milliseconds(600))
                openToTheRight(.similar(note))
                try? await Task.sleep(for: .milliseconds(2500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-similar.png")) }
                closeActiveTab()
            }
            if VersionsDemo.on, let note, let store {
                // Version history (Kore Cloud and git) over the note; then Recently deleted.
                go(.note(note))
                try? await Task.sleep(for: .milliseconds(1200))
                // Version history over the note, an older version picked.
                showHistory(of: note, at: nil)
                try? await Task.sleep(for: .milliseconds(1800))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-versions.png")) }
                historyPath = nil
                go(.trash)
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-trash.png")) }
            }
            if let note {
                go(.note(note))
                try? await Task.sleep(for: .milliseconds(1200))
                // The slash menu (a child window: shot by its screen region).
                if let window, let text = Self.textView(in: window.contentView) {
                    window.makeFirstResponder(text)
                    let end = (text.string as NSString).length
                    text.setSelectedRange(NSRange(location: end, length: 0))
                    text.insertText("\n/", replacementRange: NSRange(location: end, length: 0))
                    try? await Task.sleep(for: .milliseconds(900))
                    Self.capture(region: window.frame, to: dir.appendingPathComponent("\(mode)-slash.png"))
                    text.insertText("", replacementRange: NSRange(location: end, length: 2))
                    window.makeFirstResponder(nil)
                    // The note's end: its `![[Ada Lovelace]]` embed card under the text.
                    if let clip = text.enclosingScrollView?.contentView {
                        text.scroll(NSPoint(x: 0, y: max(0, text.bounds.height - clip.bounds.height)))
                        try? await Task.sleep(for: .milliseconds(900))
                        Self.capture(window, to: dir.appendingPathComponent("\(mode)-embed.png"))
                    }
                }
            }
            if mode == "light", let window { await propertyClickCheck(window: window, dir: dir) }
            if let window { await previewsCheck(window: window, dir: dir, mode: mode) }
            if mode == "light" { Self.alignmentCheck() }
            showsQuickOpen = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let shown = window?.attachedSheet ?? window { Self.capture(shown, to: dir.appendingPathComponent("\(mode)-search.png")) }
            showsQuickOpen = false
            try? await Task.sleep(for: .milliseconds(600))
            // The Rex study's shots: ⌘K on a word, the strip with a few tabs,
            // then the moment right after one closes.
            quickOpenSeed = "atlas"
            showsQuickOpen = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-search-atlas.png")) }
            showsQuickOpen = false
            try? await Task.sleep(for: .milliseconds(500))
            if let note {
                newTab(.note(note))
                newTab(.tasks)
                try? await Task.sleep(for: .milliseconds(1000))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-tabs.png")) }
                // ⌘ held: each tab's key in place of its icon.
                CommandKeyWatch.shared.hold(true)
                try? await Task.sleep(for: .milliseconds(600))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-tabs-keys.png")) }
                CommandKeyWatch.shared.hold(false)
                closeActiveTab()
                try? await Task.sleep(for: .milliseconds(900))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-tab-closed.png")) }
                closeActiveTab()
                try? await Task.sleep(for: .milliseconds(400))
                // ⇧⌘T brings the last one back; the shots after it see no pill.
                reopenClosedTab()
                try? await Task.sleep(for: .milliseconds(700))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-tab-reopened.png")) }
                closeActiveTab()
                if let closed = justClosed { forgetJustClosed(closed.id) }
                try? await Task.sleep(for: .milliseconds(400))
            }
            // The update card as a new version's first launch shows it, then
            // What's new opened from it (the card's job is then done).
            UserDefaults.standard.removeObject(forKey: UpdateCard.dismissedKey)
            justUpdated = true
            try? await Task.sleep(for: .milliseconds(900))
            if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-update-card.png")) }
            showsWhatsNew = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-whatsnew.png")) }
            showsWhatsNew = false
            justUpdated = false
            try? await Task.sleep(for: .milliseconds(300))
            print("[kore-mac] update card after What's new: \(UserDefaults.standard.string(forKey: UpdateCard.dismissedKey) == WhatsNew.version ? "hidden" : "STILL SHOWN")")
            try? await Task.sleep(for: .milliseconds(600))
            QuickEntry.shared.show()
            try? await Task.sleep(for: .milliseconds(1000))
            if let panel = QuickEntry.shared.window { Self.capture(panel, to: dir.appendingPathComponent("\(mode)-quickentry.png")) }
            QuickEntry.shared.close()
            try? await Task.sleep(for: .milliseconds(400))
            // A personality and an automation, so AI in Kore shows them filled.
            if let store, AgentProfiles.list(in: store.vault).isEmpty {
                _ = try? AgentProfiles.create(named: "Atlas", provider: "claude-cli", in: store.vault)
                let root = store.vault.root.path
                if Routines.shared.mine(root).isEmpty {
                    let preset = RoutinePresets.memoryCurator
                    var routine = Routine(vaultRoot: root, name: preset.name, agentSlug: "atlas", prompt: preset.prompt, schedule: preset.schedule, lastRun: Date().addingTimeInterval(-86_400))
                    routine.runs = [Routine.Run(started: Date().addingTimeInterval(-86_400), ok: true, error: nil, changed: ["agents/memory/facts.md"])]
                    Routines.shared.add(routine)
                }
            }
            // Settings opening and closing, frame by frame: the card must
            // appear in place over a still-readable window, never slide.
            if let window {
                showsSettings = true
                var last = 0
                for ms in [0, 50, 100, 200] {
                    try? await Task.sleep(for: .milliseconds(ms - last))
                    last = ms
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-settings-open-\(ms).png"))
                }
                try? await Task.sleep(for: .milliseconds(400))
                showsSettings = false
                try? await Task.sleep(for: .milliseconds(60))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-settings-close-60.png"))
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Dialogs: the same card, from any page (type editor, shortcuts).
            if let window {
                editingType = EditingType(tag: "project")
                try? await Task.sleep(for: .milliseconds(60))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-dialog-open-60.png"))
                try? await Task.sleep(for: .milliseconds(900))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-dialog-type.png"))
                editingType = nil
                try? await Task.sleep(for: .milliseconds(500))
                showsShortcuts = true
                try? await Task.sleep(for: .milliseconds(900))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-dialog-shortcuts.png"))
                showsShortcuts = false
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Settings (⌘,), the card over the window as in Tauri, page by page.
            for page in SettingsSheet.Page.allCases {
                UserDefaults.standard.set(page.rawValue, forKey: SettingsSheet.pageKey)
                showsSettings = true
                try? await Task.sleep(for: .milliseconds(1200))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-settings-\(page.rawValue).png")) }
                showsSettings = false
                try? await Task.sleep(for: .milliseconds(500))
            }
            // A folder in cards: its subfolders as folder cards (Tauri's folder-card).
            if let window, let store {
                let tree = MacFolderTree.index(store.notes)
                if let parent = tree.keys.sorted().first(where: { !$0.isEmpty && !(tree[$0] ?? []).isEmpty }) ?? tree[""]?.first {
                    UserDefaults.standard.set("cards", forKey: "kore.mac.notesLayout")
                    go(.folder(parent))
                    try? await Task.sleep(for: .milliseconds(1500))
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-folder-cards.png"))
                    UserDefaults.standard.set("list", forKey: "kore.mac.notesLayout")
                }
            }
            // A setting changed with Settings open: the card must hold still
            // (no bounce), only the page redraws.
            if let window {
                UserDefaults.standard.set(SettingsSheet.Page.appearance.rawValue, forKey: SettingsSheet.pageKey)
                showsSettings = true
                try? await Task.sleep(for: .milliseconds(900))
                UserDefaults.standard.set("teal", forKey: MacAppearance.accentKey)
                MacAppearance.accentChanged()
                for ms in [30, 120] {
                    try? await Task.sleep(for: .milliseconds(ms == 30 ? 30 : 90))
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-settings-change-\(ms).png"))
                }
                UserDefaults.standard.removeObject(forKey: MacAppearance.accentKey)
                MacAppearance.accentChanged()
                showsSettings = false
                try? await Task.sleep(for: .milliseconds(600))
            }
            // The sidebar closing and opening, frame by frame: the column
            // snaps, only its content fades in from 8 pt (Tauri's kore-rail-in).
            if let window {
                go(.today)
                try? await Task.sleep(for: .milliseconds(800))
                showsSidebar = false
                var last = 0
                for ms in [16, 75, 300] {
                    try? await Task.sleep(for: .milliseconds(ms - last))
                    last = ms
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-sidebar-close-\(ms).png"))
                }
                showsSidebar = true
                last = 0
                for ms in [16, 75, 300] {
                    try? await Task.sleep(for: .milliseconds(ms - last))
                    last = ms
                    Self.capture(window, to: dir.appendingPathComponent("\(mode)-motion-sidebar-open-\(ms).png"))
                }
            }
            // Tabs in the sidebar (Settings > Appearance): three tabs as rows, no tab bar.
            if let window {
                sidebarTabs = true
                go(.today)
                newTab(.allNotes)
                if let note { newTab(.note(note)) } else { newTab(.tasks) }
                try? await Task.sleep(for: .milliseconds(1500))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-tabs-sidebar.png"))
                showsSidebar = false
                try? await Task.sleep(for: .milliseconds(800))
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-collapsed.png"))
                showsSidebar = true
                sidebarTabs = false
                closeOthers(tabs[active].id)
                go(.today)
                try? await Task.sleep(for: .milliseconds(500))
            }
            // A block zoom: the note's first section alone, its breadcrumb above.
            if let note, let window {
                go(.note(note))
                try? await Task.sleep(for: .milliseconds(1500))
                if let text = Self.find(MacNoteTextView.self, in: window.contentView), let session = text.delegate as? EditorSession {
                    let string = text.string as NSString
                    let section = string.range(of: "\n## ")
                    let item = string.range(of: "\n- ")
                    let at = section.location != NSNotFound ? section.location + 1 : item.location != NSNotFound ? item.location + 1 : nil
                    if let at {
                        window.makeFirstResponder(text)
                        text.setSelectedRange(NSRange(location: at + 3, length: 0))
                        session.zoom(in: true)
                        try? await Task.sleep(for: .milliseconds(700))
                        Self.capture(window, to: dir.appendingPathComponent("\(mode)-zoom.png"))
                        session.zoom(into: nil)
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                    // The block grip by a list item, and a drag's landing line two lines down.
                    if item.location != NSNotFound, let rect = text.firstLineFrame(BlockModel.line(at: item.location + 1, in: string)) {
                        text.scroll(NSPoint(x: 0, y: max(0, rect.minY - 160)))
                        try? await Task.sleep(for: .milliseconds(300))
                        text.placeGrip(at: NSPoint(x: rect.minX + 4, y: rect.midY))
                        let below = NSMaxRange(BlockModel.line(at: item.location + 1, in: string))
                        let target = below < string.length ? NSMaxRange(string.lineRange(for: NSRange(location: below, length: 0))) : nil
                        text.showDrop(at: target)
                        try? await Task.sleep(for: .milliseconds(400))
                        Self.capture(window, to: dir.appendingPathComponent("\(mode)-grip.png"))
                        text.showDrop(at: nil)
                        text.hideGrip()
                    }
                    // The table grid and a coloured code block, the caret away from both.
                    let table = string.range(of: "\n| Step")
                    if table.location != NSNotFound, let rect = text.firstLineFrame(BlockModel.line(at: table.location + 1, in: string)) {
                        text.setSelectedRange(NSRange(location: 0, length: 0))
                        text.scroll(NSPoint(x: 0, y: max(0, rect.minY - 120)))
                        try? await Task.sleep(for: .milliseconds(400))
                        Self.capture(window, to: dir.appendingPathComponent("\(mode)-table.png"))
                    }
                }
            }
            // The link card: the note page, the card over its first [[link]].
            if let note, let window {
                go(.note(note))
                try? await Task.sleep(for: .milliseconds(1500))
                if let text = Self.find(MacNoteTextView.self, in: window.contentView),
                   let storage = text.textStorage, storage.length > 0 {
                    // The first link a reader can see: frontmatter links are folded to zero height.
                    var found: (String, NSRect)?
                    storage.enumerateAttribute(.macLink, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                        guard let target = value as? String, linkedNote(target) != nil else { return }
                        if let rect = text.glyphRect(for: range), rect.height > 4 { found = (target, rect); stop.pointee = true }
                    }
                    if let (target, rect) = found {
                        LinkPeek.shared.holdOpen = true
                        LinkPeek.shared.show(target, at: rect, in: text)
                        try? await Task.sleep(for: .milliseconds(900))
                        Self.capture(region: window.frame, to: dir.appendingPathComponent("\(mode)-linkpeek.png"))
                        LinkPeek.shared.holdOpen = false
                        LinkPeek.shared.close()
                    }
                }
            }
            // Settings > Appearance at work: a teal accent and large note text.
            UserDefaults.standard.set("teal", forKey: MacAppearance.accentKey)
            UserDefaults.standard.set("large", forKey: MacAppearance.textSizeKey)
            MacAppearance.changed()
            go(.today)
            try? await Task.sleep(for: .milliseconds(1500))
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 700 }) {
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-accent.png"))
            }
            UserDefaults.standard.removeObject(forKey: MacAppearance.accentKey)
            UserDefaults.standard.removeObject(forKey: MacAppearance.textSizeKey)
            MacAppearance.changed()
            try? await Task.sleep(for: .milliseconds(800))
        }
        // The Liquid Glass mock: the same pages with glass on, shot from the
        // screen (the desktop behind the window is part of the look).
        UserDefaults.standard.set(MacLook.liquidGlass.rawValue, forKey: MacLook.key)
        // The runner's desktop is flat grey: a colourful wallpaper behind the
        // window, as a real desktop would be, so the glass has something to show.
        let backdrop = Self.backdrop(behind: window)
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            var glassPages: [(String, MacRoute)] = [("today", .today), ("all", .allNotes)]
            if let note { glassPages.append(("note", .note(note))) }
            for (name, route) in glassPages {
                go(route)
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(region: window.frame, to: dir.appendingPathComponent("glass-\(mode)-\(name).png")) }
            }
            showsQuickOpen = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let window { Self.capture(region: window.frame, to: dir.appendingPathComponent("glass-\(mode)-search.png")) }
            showsQuickOpen = false
            try? await Task.sleep(for: .milliseconds(600))
        }
        // Mario's own look (2026-12-16): glass on Midnight, Types and
        // Folders closed: the ground under the sidebar against the page card.
        let shelves = ["kore.mac.shelf.Types", "kore.mac.shelf.Folders"]
        shelves.forEach { UserDefaults.standard.set(false, forKey: $0) }
        UserDefaults.standard.set(KoreTheme.midnight.rawValue, forKey: MacAppearance.themeKey)
        MacAppearance.applyTheme()
        go(.allNotes)
        try? await Task.sleep(for: .milliseconds(400))
        go(.today)
        try? await Task.sleep(for: .milliseconds(1500))
        if let window { Self.capture(region: window.frame, to: dir.appendingPathComponent("glass-midnight-today.png")) }
        shelves.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        UserDefaults.standard.removeObject(forKey: MacAppearance.themeKey)
        MacAppearance.applyTheme()
        UserDefaults.standard.removeObject(forKey: MacLook.key)
        backdrop?.close()
        for (name, ms) in Perf.shared.summary().map({ ($0.name, $0.median) }) { print("[kore-mac] perf \(name) \(ms)") }
        // The motion demo last, recorded from here: a second launch on the
        // runner never got a window, and its ticks would change the shots.
        NSApp.appearance = nil
        await MotionDemo.runIfAsked(self, window: window)
        NSApp.terminate(nil)
    }

    /// Reproduce the sidebar, version history and the narrow split on a test vault.
    private func paneCheck(_ window: NSWindow, dir: URL) async {
        func shot(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(650))
            Self.capture(window, to: dir.appendingPathComponent(name + ".png"))
        }
        showsSidebar = false
        sidebarTabs = true
        go(.today)
        await shot("daily")
        showsSidebar = true
        await shot("sidebar")
        toggleHistory()
        await shot("history")
        toggleHistory()
        showsSidebar = false
        try? await Task.sleep(for: .milliseconds(60))
        showsSidebar = true
        sidebarTabs = false
        await shot("reversed")
        go(.allNotes)
        split(.right, route: .graph)
        await shot("graph")
        go(.memory)
        await shot("memory")
        go(.type("project"))
        await shot("collection")
        window.setContentSize(NSSize(width: 780, height: 600))
        await shot("narrow")
        toggleZoom()
        await shot("zoom")
        toggleZoom()
        closeActiveTab()
        await shot("single")
    }

    /// A note shaped like a real vault's (a title heading, loose `tldr`,
    /// `company`, `up`, `pinned`): a real click on its `tldr` value must give
    /// the field the keyboard, and Return must write the typed words to the
    /// file. Logs `property_edit ok` or what failed, and shoots the panel.
    private func propertyClickCheck(window: NSWindow, dir: URL) async {
        guard let store else { return }
        let path = "Inbox/Property click.md"
        let start = "---\ntldr: Short summary\ncompany: \"[[Acme]]\"\nup: \"[[Projects]]\"\npinned: true\nscore: 3\n---\n\n# Property click\n\nThe body.\n"
        try? FileManager.default.createDirectory(at: store.vault.url(for: "Inbox"), withIntermediateDirectories: true)
        try? start.write(to: store.vault.url(for: path), atomically: true, encoding: .utf8)
        store.noteChangedOnDisk(path)
        go(.note(path))
        try? await Task.sleep(for: .milliseconds(1500))
        Self.capture(window, to: dir.appendingPathComponent("light-properties.png"))
        guard let text = Self.textView(in: window.contentView) as? MacNoteTextView, let panel = text.titleAccessory else {
            print("[kore-mac] property_edit fail no-panel"); return
        }
        guard let field = Self.propertyFields(in: panel).first(where: { $0.string == "Short summary" }) else {
            print("[kore-mac] property_edit fail no-field fields=\(Self.propertyFields(in: panel).map(\.string)) panel=\(panel.frame) hidden=\(panel.isHidden)"); return
        }
        let spot = field.convert(NSPoint(x: min(24, field.bounds.width / 2), y: field.bounds.midY), to: nil)
        let hit = window.contentView?.hitTest(window.contentView?.convert(spot, from: nil) ?? spot)
        print("[kore-mac] property_hit \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
        // Queued, not sent: a text field's mouseDown tracks the mouse until
        // it pulls the mouseUp from the queue.
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: kind, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        guard let editor = window.firstResponder as? PropertyTextView else {
            print("[kore-mac] property_edit fail focus=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") key=\(window.isKeyWindow) active=\(NSApp.isActive)"); return
        }
        editor.moveToEndOfDocument(nil)
        editor.insertText(" edited", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try? await Task.sleep(for: .milliseconds(1200))
        Self.capture(window, to: dir.appendingPathComponent("light-properties-edited.png"))
        let saved = (try? store.vault.read(path)) ?? ""
        print(saved.contains("tldr: Short summary edited") ? "[kore-mac] property_edit ok" : "[kore-mac] property_edit fail file=\(saved.prefix(120).debugDescription)")
        window.makeFirstResponder(nil)
    }

    /// A pasted X post and a YouTube video with the snapshots Tauri saves,
    /// one under a list item: both must draw as their Preview cards. Logs
    /// `previews N` (the lines drawn as cards) and shoots the note.
    /// Icons beside text sit on the text's first line, not above it: lays
    /// out an icon row at each text size, one line and two, and logs
    /// `[kore-mac] align ok` or each row whose icon centre is more than
    /// 1 pt off the first line's centre.
    @MainActor
    static func alignmentCheck() {
        final class Frames { var icon: [String: CGRect] = [:]; var text: [String: CGRect] = [:] }
        let frames = Frames()
        let cases: [(String, CGFloat, String)] = [
            ("xs", MacTokens.textXs, "Apple's model is still downloading."),
            ("sm", MacTokens.textSm, "The cursor stays an arrow over Settings."),
            ("xs-wrap", MacTokens.textXs, String(repeating: "A long line that wraps onto a second line. ", count: 4)),
        ]
        let probe = VStack(alignment: .leading, spacing: 12) {
            ForEach(cases, id: \.0) { name, size, words in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    KoreIcon(name: "Info", size: 14).onFirstTextLine(size)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.icon[name] = $0 }
                    Text(words).font(MacTokens.font(size)).frame(width: 260, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.text[name] = $0 }
                }
            }
        }
        .padding(10)
        let host = NSHostingView(rootView: probe)
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 260)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        var off: [String] = []
        for (name, size, _) in cases {
            guard let icon = frames.icon[name], let text = frames.text[name] else { off.append("\(name) unmeasured"); continue }
            // The first line's box: one line height from the text's top.
            let line = MacTokens.scaledInter(size)
            let lineHeight = ceil(line.ascender - line.descender + line.leading)
            let delta = icon.midY - (text.minY + lineHeight / 2)
            if abs(delta) > 1 { off.append("\(name) \(String(format: "%.1f", delta))pt") }
        }
        print("[kore-mac] align " + (off.isEmpty ? "ok" : "fail " + off.joined(separator: ", ")))
    }

    private func previewsCheck(window: NSWindow, dir: URL, mode: String) async {
        guard let store else { return }
        let path = "Inbox/Previews.md"
        let post = #"![](https://x.com/kore/status/1868000000000000000)<!-- {"snapshot":{"kind":"x-post","data":{"id":"1868000000000000000","createdAt":"2026-12-17T09:30:00.000Z","lang":"en","author":{"name":"Kore ✦","handle":"kore","avatar":"https://pbs.twimg.com/profile_images/none.jpg"},"body":[{"type":"text","text":"Notes that agents can read and write, in plain Markdown you own.\n\nNative on the Mac, at 120 Hz."}],"quote":{"id":"1867000000000000000","createdAt":"2026-12-16T18:00:00.000Z","author":{"name":"Ada","handle":"ada"},"body":[{"type":"text","text":"What would a memory vault for every agent look like?"}]}}}} -->"#
        let video = #"![](https://www.youtube.com/watch?v=dQw4w9WgXcQ)<!-- {"snapshot":{"kind":"youtube-video","data":{"title":"How Kore keeps every agent's memory","author_name":"Kore"}}} -->"#
        let start = "# Previews\n\n- A post worth keeping\n  \(post)\n\n\(video)\n\nThe end.\n"
        try? FileManager.default.createDirectory(at: store.vault.url(for: "Inbox"), withIntermediateDirectories: true)
        try? start.write(to: store.vault.url(for: path), atomically: true, encoding: .utf8)
        store.noteChangedOnDisk(path)
        go(.note(path))
        try? await Task.sleep(for: .milliseconds(2500))
        var cards = 0
        if let storage = Self.textView(in: window.contentView)?.textStorage {
            storage.enumerateAttribute(.macPost, in: NSRange(location: 0, length: storage.length)) { value, _, _ in if value != nil { cards += 1 } }
        }
        print("[kore-mac] previews \(cards)")
        Self.capture(window, to: dir.appendingPathComponent("\(mode)-previews.png"))
    }

    /// The properties typed in place under `view`.
    static func propertyFields(in view: NSView) -> [PropertyTextView] {
        (view as? PropertyTextView).map { [$0] } ?? view.subviews.flatMap { propertyFields(in: $0) }
    }

    static func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? MacNoteTextView { return text }
        for sub in view.subviews { if let found = textView(in: sub) { return found } }
        return nil
    }

    /// Every view under `view`, `view` included.
    static func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    /// The controls of an accessibility tree: label (or role) and screen frame.
    static func controls(in element: Any, depth: Int = 0) -> [(label: String, frame: NSRect)] {
        guard depth < 40, let node = element as? NSAccessibilityProtocol else { return [] }
        var out: [(label: String, frame: NSRect)] = []
        let roles: Set<NSAccessibility.Role> = [.button, .popUpButton, .menuButton, .textField, .checkBox, .radioButton, .comboBox]
        if let role = node.accessibilityRole(), roles.contains(role), !node.accessibilityFrame().isEmpty {
            out.append((node.accessibilityLabel() ?? role.rawValue, node.accessibilityFrame()))
        }
        for child in node.accessibilityChildren() ?? [] { out += controls(in: child, depth: depth + 1) }
        return out
    }

    /// The pane corner's buttons, by the names `PaneCorner` gives them.
    static let cornerLabels: Set<String> = ["Move this pane", "Split", "More", "Close pane"]

    /// Each page kind in the right pane of a split, with the tabs in the
    /// sidebar (the page's ••• in the corner row too): any
    /// page control under a corner button, and how far the two panes' corner
    /// rows sit from each other and from each page's own top row.
    func checkPaneCorners(note: String, window: NSWindow, dir: URL, mode: String) async {
        let tabs = sidebarTabs
        sidebarTabs = true
        defer { sidebarTabs = tabs }
        for route in [MacRoute.allNotes, .chat, .tasks, .graph, .memory, .today, .note(note)] {
            newTab(.note(note))
            split(.right, route: route)
            try? await Task.sleep(for: .milliseconds(1200))
            guard let area = Self.find(PaneArea.self, in: window.contentView) else { continue }
            let boxes = area.subviews.compactMap { $0 as? PaneBox }.sorted { $0.frame.minX < $1.frame.minX }
            let rows = boxes.map { Self.controls(in: $0) }
            let corners = rows.map { $0.filter { Self.cornerLabels.contains($0.label) } }
            let mids = corners.compactMap { $0.first?.frame.midY }
            let drift = (mids.max() ?? 0) - (mids.min() ?? 0)
            var hits: [String] = []
            for (row, corner) in zip(rows, corners) {
                let zone = corner.map(\.frame).reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -2, dy: -2)
                hits += row.filter { !Self.cornerLabels.contains($0.label) && $0.frame.intersects(zone) }.map(\.label)
                // Each corner's buttons never cover one another.
                for (i, one) in corner.enumerated() {
                    for other in corner.dropFirst(i + 1) where one.frame.insetBy(dx: 1, dy: 1).intersects(other.frame) {
                        hits.append("\(one.label)×\(other.label)")
                    }
                }
            }
            let names = corners.map { $0.map(\.label).joined(separator: ",") }.joined(separator: " | ")
            print("[kore-mac] corner \(route.signpost): overlaps [\(hits.joined(separator: ", "))] drift \(Int(drift)) buttons \(names)")
            if route == .allNotes || route == .chat {
                Self.capture(window, to: dir.appendingPathComponent("\(mode)-corner-\(route.signpost).png"))
            }
            closeActiveTab(); closeActiveTab()
        }
    }

    /// A rectangle of the screen (AppKit coordinates), child windows included.
    /// The first view of `type` under `view`.
    static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view, !view.isHidden else { return nil }
        if let hit = view as? T { return hit }
        for child in view.subviews { if let hit = find(type, in: child) { return hit } }
        return nil
    }

    static func capture(region: NSRect, to url: URL) {
        let height = NSScreen.screens.first?.frame.height ?? region.maxY
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-R", "\(Int(region.minX)),\(Int(height - region.maxY)),\(Int(region.width)),\(Int(region.height))", url.path]
        try? shot.run()
        shot.waitUntilExit()
        print("[kore-mac] snapshot \(url.lastPathComponent)")
    }

    /// A wallpaper-like window filling the screen just behind `window`.
    private static func backdrop(behind window: NSWindow?) -> NSWindow? {
        guard let window, let screen = window.screen ?? NSScreen.main else { return nil }
        let frame = screen.frame
        let image = NSImage(size: frame.size, flipped: false) { rect in
            let colors: [(NSColor, CGPoint, CGFloat)] = [
                (NSColor(red: 0.42, green: 0.30, blue: 0.95, alpha: 1), CGPoint(x: 0.15, y: 0.8), 0.75),
                (NSColor(red: 0.98, green: 0.55, blue: 0.35, alpha: 1), CGPoint(x: 0.85, y: 0.25), 0.7),
                (NSColor(red: 0.20, green: 0.65, blue: 0.85, alpha: 1), CGPoint(x: 0.6, y: 0.9), 0.55),
            ]
            NSColor(red: 0.16, green: 0.12, blue: 0.35, alpha: 1).setFill()
            rect.fill()
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            for (color, at, radius) in colors {
                let center = CGPoint(x: rect.width * at.x, y: rect.height * at.y)
                let gradient = CGGradient(colorsSpace: nil, colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: rect.width * radius, options: [])
            }
            return true
        }
        let back = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        back.isReleasedWhenClosed = false
        back.contentView = NSImageView(image: image)
        back.order(.below, relativeTo: window.windowNumber)
        return back
    }

    /// The window as the screen shows it, Liquid Glass and sheets included:
    /// `screencapture` of the window by its number. An offscreen `cacheDisplay` cannot draw
    /// glass (it comes out as a flat placeholder), so it is only the fallback.
    static func capture(_ window: NSWindow, to url: URL) {
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        try? shot.run()
        shot.waitUntilExit()
        if !FileManager.default.fileExists(atPath: url.path), let view = window.contentView?.superview ?? window.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        print("[kore-mac] snapshot \(url.lastPathComponent)")
    }
}
