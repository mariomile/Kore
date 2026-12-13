import SwiftUI

/// The menu bar: every command with the Tauri app's shortcut.
struct KoreCommands: Commands {
    let session: MacSession

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note") { session.newNote() }.keyboardShortcut("n")
            Button("New Tab") { session.newTab() }.keyboardShortcut("t")
            Button("Open Vault…") { session.chooseVault() }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") { session.closeActiveTab() }.keyboardShortcut("w")
        }
        CommandMenu("Go") {
            Button("Search…") { session.showsQuickOpen = true }.keyboardShortcut("k")
            Button("Quick Open…") { session.showsQuickOpen = true }.keyboardShortcut("o")
            Divider()
            Button("Today") { session.go(.today) }.keyboardShortcut("d")
            Button("All Notes") { session.go(.allNotes) }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Tasks") { session.go(.tasks) }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Chat") { session.go(.chat) }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Graph") { session.go(.graph) }.keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("Back") { session.goBack() }.keyboardShortcut("[")
            Button("Forward") { session.goForward() }.keyboardShortcut("]")
            Divider()
            Button("Previous Day") { session.stepDay(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next Day") { session.stepDay(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        CommandGroup(replacing: .help) {
            Button("What’s New in Kore") { session.showsWhatsNew = true }
        }
        CommandGroup(after: .sidebar) {
            Button("Toggle Sidebar") { session.showsSidebar.toggle() }.keyboardShortcut("\\")
            Button("Toggle Context Panel") { session.showsInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
