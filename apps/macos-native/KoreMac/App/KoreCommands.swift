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
            // ⌘T is Tasks (Tauri), so a new tab takes ⌥⌘T and ⇧⌘T reopens,
            // as in every browser.
            Button("New Tab") { session.newTab() }.keyboardShortcut("t", modifiers: [.command, .option])
            Button("Reopen Closed Tab") { withAnimation(MacTokens.snappy) { session.reopenClosedTab() } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(session.closedTabs.isEmpty)
            Divider()
            Button("Open Vault…") { session.chooseVault() }
        }
        CommandGroup(replacing: .saveItem) {
            Button(session.tabs[session.active].isSplit ? "Close Pane" : "Close Tab") { session.closeActiveTab() }.keyboardShortcut("w")
                .accessibilityIdentifier("menu.closeTab")
        }
        // Tauri's bindings (lib/shortcuts.ts): ⌘T Tasks, ⌘J Chat, ⇧⌘\\ the
        // context panel, ⌃Tab between tabs. ⇧⌘G stays Find Previous.
        CommandMenu("Go") {
            Button("Search…") { session.showsQuickOpen = true }.keyboardShortcut("k")
            Button("Quick Open…") { session.showsQuickOpen = true }.keyboardShortcut("o")
            Divider()
            Button("Today") { session.go(.today) }.keyboardShortcut("d")
            Button("All Notes") { session.go(.allNotes) }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Tasks") { session.go(.tasks) }.keyboardShortcut("t")
            Button("Chat") { session.go(.chat) }.keyboardShortcut("j")
            Button("Graph") { session.go(.graph) }
            Button("Canvases") { session.go(.canvases) }
            Button("Bases") { session.go(.base("", nil)) }
            Button("Memory") { session.go(.memory) }
            Button("Insights") { session.go(.insights) }
            Button("Activity") { session.go(.activity) }
            Button("Recently Deleted") { session.go(.trash) }
            Divider()
            Button("Back") { session.goBack() }.keyboardShortcut("[")
            Button("Forward") { session.goForward() }.keyboardShortcut("]")
            Divider()
            Button("Previous Day") { session.stepDay(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next Day") { session.stepDay(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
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
            // No shortcut, as Tauri: the one command that rewrites prose in
            // every note stays out of reach of a mistyped chord.
            Button("Replace in Vault…") { session.replacing = VaultReplaceRequest(seed: "") }
        }
        CommandGroup(replacing: .help) {
            Button("What’s New in Kore") { session.showsWhatsNew = true }
            Button("Keyboard Shortcuts") { session.showsShortcuts = true }.keyboardShortcut("/", modifiers: .command)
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
            Button(MacAppearance.focusMode ? "Leave Focus Mode" : "Focus Mode") {
                UserDefaults.standard.set(!MacAppearance.focusMode, forKey: MacAppearance.focusModeKey)
                NotificationCenter.default.post(name: .koreFocusMode, object: nil)
            }
            .keyboardShortcut("f", modifiers: [.command, .control, .shift])
        }
    }
}
