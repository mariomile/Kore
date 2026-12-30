import SwiftUI

/// The menu bar: every command with the Tauri app's shortcut.
struct KoreCommands: Commands {
    let session: MacSession

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { withAnimation(MacTokens.smooth) { session.showsSettings = true } }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Updates.shared.check() }
                .disabled(!Updates.shared.available)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Note") { session.newNote() }.keyboardShortcut("n")
            Button("New Chat") { session.chat.newChat(); session.go(.chat) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button(MacMemoRecorder.shared.recording ? "Stop and Save Audio Memo" : "Record Audio Memo") {
                if let store = session.store { MacMemoRecorder.shared.toggle(vault: store.vault) }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(session.store == nil)
            // ⌘T is Tasks (Tauri), so a new tab takes ⌥⌘T and ⇧⌘T reopens,
            // as in every browser.
            Button("New Tab") { session.newTab() }.keyboardShortcut("t", modifiers: [.command, .option])
            Button("Reopen Closed Tab") { withAnimation(MacTokens.snappy) { session.reopenClosedTab() } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(session.closedTabs.isEmpty)
            Divider()
            Button("Open Vault…") { session.chooseVault() }
            Button("Open from GitHub…") { session.opensFromGitHub = true }
            LivePageShareCommands(session: session)
            Divider()
            // Here and not in .saveItem: macOS 27 never shows that group, and
            // its own Close, the window's, stands there on ⌘W.
            Button(session.tabs[session.active].isSplit ? "Close Pane" : "Close Tab") {
                if let window = NSApp.keyWindow, !CloseKey.holdsTabs(window) {
                    window.performClose(nil)
                } else {
                    session.closeActiveTab()
                }
            }
            .keyboardShortcut("w")
            .accessibilityIdentifier("menu.closeTab")
            // Kore's own, always on these keys: macOS writes its Close anew each
            // time the menu opens, so a name and a key given to it don't last.
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        // Tauri's bindings (lib/shortcuts.ts): ⌘T Tasks, ⌘J Chat, ⇧⌘\\ the
        // context panel, ⌃Tab between tabs. ⇧⌘G stays Find Previous.
        CommandMenu("Go") {
            Button("Search…") { session.openPalette(on: "") }.keyboardShortcut("k")
            Button("Quick Open…") { session.openPalette(on: "") }.keyboardShortcut("o")
            Button("Pages and Commands…") { session.openPalette(on: ">") }.keyboardShortcut("p")
            Divider()
            Button("Today") { session.go(.today) }.keyboardShortcut("d")
            Button("All Notes") { session.go(.allNotes) }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Tasks") { session.go(.tasks) }.keyboardShortcut("t")
            Button("Chat") { session.go(.chat) }.keyboardShortcut("j")
            Button("Graph") { session.go(.graph) }
            Button("Canvases") { session.go(.canvases) }
            Button("Live Pages") { session.go(.livePages) }
            Button("Bases") { session.go(.base("", nil)) }
            Button("Memory") { session.go(.memory) }
            Button("Insights") { session.go(.insights) }
            Button("Activity") { session.go(.activity) }
            Button("Browser") { session.go(.browser) }
            Button("Recently Deleted") { session.go(.trash) }
            Divider()
            Button("Back") { session.goBack() }.keyboardShortcut("[")
            Button("Forward") { session.goForward() }.keyboardShortcut("]")
            Divider()
            // In a split ⌥⌘← and ⌥⌘→ reach the pane on that side, as Tauri's;
            // where there is none they step the day.
            Button("Previous Day") { session.stepDay(-1) }
                .keyboardShortcut(session.hasPane(toward: .left) ? nil : PaneTree.Side.left.shortcut)
            Button("Next Day") { session.stepDay(1) }
                .keyboardShortcut(session.hasPane(toward: .right) ? nil : PaneTree.Side.right.shortcut)
        }
        CommandGroup(before: .windowList) {
            Button("Show Next Tab") { session.stepTab(1) }.keyboardShortcut(.tab, modifiers: [.control])
            Button("Show Previous Tab") { session.stepTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            // ⌥⌘1–⌥⌘8 the tab in that place, ⌥⌘9 the last (Safari's order;
            // ⌘0–⌘6 are the editor's headings and body text).
            ForEach(1...9, id: \.self) { n in
                Button(n == 9 ? "Show Last Tab" : "Show Tab \(n)") { session.selectTab(number: n) }
                    .keyboardShortcut(KeyEquivalent(Character(String(n))), modifiers: [.command, .option])
            }
            Divider()
        }
        CommandGroup(after: .textEditing) {
            // SwiftUI's Edit menu comes without Find.
            Button("Find in Note…") { session.find(.open) }.keyboardShortcut("f")
            Button("Find Next") { session.find(.next) }.keyboardShortcut("g")
            Button("Find Previous") { session.find(.previous) }.keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            // No shortcut, as Tauri: the one command that rewrites prose in
            // every note stays out of reach of a mistyped chord.
            Button("Replace in Vault…") { session.replacing = VaultReplaceRequest(seed: "") }
        }
        // The table the caret is in, with what its handles do (TableHandles).
        CommandMenu("Format") {
            Menu("Table") {
                ForEach(TableEdit.allCases, id: \.self) { command in
                    if [.sortAscending, .deleteRow].contains(command) { Divider() }
                    Button(command.title) { EditorSession.editTable(command) }
                }
            }
        }
        CommandGroup(replacing: .help) {
            Button("What’s New in Kore") { session.showsWhatsNew = true }
            Button("Keyboard Shortcuts") { session.showsShortcuts = true }.keyboardShortcut("/", modifiers: .command)
            Button("Show Logs") { session.showLogs() }
        }
        CommandGroup(after: .sidebar) {
            Button("Toggle Sidebar") { session.showsSidebar.toggle() }.keyboardShortcut("\\")
            Button(session.historyPath == nil ? "Version History" : "Close Version History") { session.toggleHistory() }
                .keyboardShortcut("h", modifiers: [.command, .option])
            Button("Similar Notes") { session.showSimilar() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(session.notePath(of: session.route) == nil)
            Divider()
            // Tauri's split bindings (pane-corner-controls.tsx).
            Button("Split Right") { session.split(.right) }.keyboardShortcut("\\", modifiers: [.command, .option])
            Button("Split Down") { session.split(.bottom) }.keyboardShortcut("\\", modifiers: [.command, .option, .shift])
            Button(session.tabs[session.active].zoomed == nil ? "Zoom Pane" : "Show All Panes") { session.toggleZoom() }
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .disabled(!session.tabs[session.active].isSplit)
            ForEach(PaneTree.Side.allCases, id: \.self) { side in
                let there = session.hasPane(toward: side)
                Button(side.focusTitle) { session.focusPane(toward: side) }
                    .keyboardShortcut(there ? side.shortcut : nil)
                    .disabled(!there)
            }
            Divider()
            Button("Toggle Theme") { MacAppearance.toggleTheme() }
            Button(MacAppearance.focusMode ? "Leave Focus Mode" : "Focus Mode") {
                UserDefaults.standard.set(!MacAppearance.focusMode, forKey: MacAppearance.focusModeKey)
                NotificationCenter.default.post(name: .koreFocusMode, object: nil)
            }
            .keyboardShortcut("f", modifiers: [.command, .control, .shift])
        }
    }
}

extension PaneTree.Side {
    /// "Focus Pane on the Left": the menu's words for the pane over there.
    var focusTitle: String {
        switch self {
        case .left: "Focus Pane on the Left"
        case .right: "Focus Pane on the Right"
        case .top: "Focus Pane Above"
        case .bottom: "Focus Pane Below"
        }
    }

    /// ⌥⌘ and the arrow that points there.
    var shortcut: KeyboardShortcut {
        let arrow: KeyEquivalent = switch self {
        case .left: .leftArrow
        case .right: .rightArrow
        case .top: .upArrow
        case .bottom: .downArrow
        }
        return KeyboardShortcut(arrow, modifiers: [.command, .option])
    }
}

/// ⌘W in the window with the tabs is the pane's or the tab's. macOS 27 keeps a
/// Close of its own on those keys and gives them to that one, which closes the
/// window, so Kore takes them before the menus do.
@MainActor
enum CloseKey {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isClose(event), let window = NSApp.keyWindow, holdsTabs(window), let session = MacSession.current else { return event }
            session.closeActiveTab()
            return nil
        }
    }

    static func holdsTabs(_ window: NSWindow) -> Bool { window.identifier?.rawValue.hasPrefix("main") == true }

    static func isClose(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "w"
    }
}
